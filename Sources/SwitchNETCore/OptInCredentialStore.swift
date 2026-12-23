import Foundation

public enum CredentialDomain: String, Sendable {
    case user = "User keychain", system = "System keychain"
}

/// Why macOS did not hand over its own saved password. Contains no credential, SSID or keychain error description.
public enum CredentialAccessResult: Equatable, Sendable {
    case notFound, denied, cancelled, interactionUnavailable, noCredentialReturned, profilesUnavailable
    case failed(Int32)
}

/// A password the user typed or pasted, handed to the vault once and then wiped.
/// It has no accessor outside `consume`, and compares by identity.
public final class EnteredCredential: @unchecked Sendable, Equatable {
    private let lock = NSLock()
    private var bytes: [UInt8]?

    public init(_ text: String) { bytes = Array(text.utf8) }

    /// Returns the password once; later calls return nil.
    public func consume() -> [UInt8]? {
        lock.withLock {
            defer { wipe() }
            return bytes
        }
    }

    private func wipe() {
        if bytes != nil { bytes!.withUnsafeMutableBufferPointer { $0.update(repeating: 0) } }
        bytes = nil
    }

    public func discard() { lock.withLock { wipe() } }

    /// WPA passphrases are 8–63 printable ASCII characters, or 64 hexadecimal digits.
    public static func isValidPassphrase(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        if scalars.count == 64 { return scalars.allSatisfy { $0.properties.isASCIIHexDigit } }
        return (8 ... 63).contains(scalars.count) && scalars.allSatisfy { (0x20 ... 0x7E).contains($0.value) }
    }

    public static func == (lhs: EnteredCredential, rhs: EnteredCredential) -> Bool { lhs === rhs }
}

public enum StoredCredentialRequest: Equatable, Sendable {
    case list
    /// The stored networks whose password macOS won't release without asking the user. Never asks.
    case needingPermission
    case importFrom(NetworkID, CredentialDomain)
    /// Store a password the user entered, without reading any macOS keychain.
    /// Replacing updates an existing copy in one step, so a failure keeps the old one.
    case storeEntered(NetworkID, EnteredCredential, replacing: Bool = false)
    case verify(NetworkID)
    case remove(NetworkID)
}

/// Password material never crosses this interface.
public enum StoredCredentialResult: Equatable, Sendable {
    case networks([NetworkID])
    case stored, alreadyStored, readable, removed, absent, invalidPassword
    case unknownNetwork, unsupportedNetwork, excluded, unavailable, busy, cancelled
    case sourceFailure(CredentialAccessResult)
    case storageFailure(Int32)
    case cleanupRequired(Int32)
}

/// Revocation is observable from synchronous worker queues waiting for OS authorization.
public final class CredentialStorageConsent: @unchecked Sendable {
    private let lock = NSLock()
    private var revoked = false
    public init() {}
    public var isRevoked: Bool { lock.withLock { revoked } }
    public func revoke() { lock.withLock { revoked = true } }
}

public protocol NetworkCredentialVault: Sendable {
    func perform(_ request: StoredCredentialRequest, consent: CredentialStorageConsent) async -> StoredCredentialResult
}

/// Compensates only a new insert if consent is revoked during a blocking Keychain write.
public enum CredentialStorageCommit {
    public static func perform(consent: CredentialStorageConsent,
                               insert: () -> StoredCredentialResult,
                               removeNewCopy: () -> Int32) -> StoredCredentialResult {
        guard !consent.isRevoked else { return .cancelled }
        let result = insert()
        guard result == .stored, consent.isRevoked else { return result }
        let cleanupStatus = removeNewCopy()
        return cleanupStatus == 0 ? .cancelled : .cleanupRequired(cleanupStatus)
    }
}

public actor OptInCredentialStore {
    private let vault: (any NetworkCredentialVault)?
    private var running = false

    public init(vault: (any NetworkCredentialVault)?) { self.vault = vault }

    public func perform(_ request: StoredCredentialRequest, known: Set<NetworkID>, eligible: Set<NetworkID>,
                        excluded: Set<NetworkID>, consent: CredentialStorageConsent) async -> StoredCredentialResult {
        // An entered password never outlives its request, whatever the outcome.
        defer { if case let .storeEntered(_, credential, _) = request { credential.discard() } }
        guard let vault else { return .unavailable }
        guard !running else { return .busy }
        guard !consent.isRevoked, !Task.isCancelled else { return .cancelled }
        switch request {
        case let .importFrom(network, _), let .storeEntered(network, _, _):
            guard known.contains(network) else { return .unknownNetwork }
            guard !excluded.contains(network) else { return .excluded }
            guard eligible.contains(network), !network.ssid.isEmpty, network.ssid.count <= 32 else { return .unsupportedNetwork }
        default:
            break
        }
        // Removing a stored copy must remain possible after its Wi-Fi profile is forgotten or excluded.
        running = true
        defer { running = false }
        return await vault.perform(request, consent: consent)
    }
}

public enum StoredCredentialIdentity {
    public static let service = "local.switchnet.saved-wifi.v1"

    public static func account(for network: NetworkID) -> String {
        "v1:\(network.security):\(network.ssid.base64EncodedString())"
    }

    public static func network(for account: String) -> NetworkID? {
        let parts = account.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "v1", let security = Int(parts[1]), security >= 0,
              let ssid = Data(base64Encoded: String(parts[2])), !ssid.isEmpty, ssid.count <= 32 else { return nil }
        return NetworkID(ssid: ssid, security: security)
    }
}
