import Foundation

public enum StoredCredentialRequest: Equatable, Sendable {
    case list
    case importFrom(NetworkID, CredentialDomain)
    case verify(NetworkID)
    case remove(NetworkID)
}

/// Password material never crosses this interface.
public enum StoredCredentialResult: Equatable, Sendable {
    case networks([NetworkID])
    case stored, alreadyStored, readable, removed, absent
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
        guard let vault else { return .unavailable }
        guard !running else { return .busy }
        guard !consent.isRevoked, !Task.isCancelled else { return .cancelled }
        if case let .importFrom(network, _) = request {
            guard known.contains(network) else { return .unknownNetwork }
            guard !excluded.contains(network) else { return .excluded }
            guard eligible.contains(network), !network.ssid.isEmpty, network.ssid.count <= 32 else { return .unsupportedNetwork }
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
