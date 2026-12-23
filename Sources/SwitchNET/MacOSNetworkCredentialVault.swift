#if os(macOS)
import CoreWLAN
import Foundation
import Security
import SwitchNETCore

struct MacOSNetworkCredentialVault: NetworkCredentialVault {
    private let queue = DispatchQueue(label: "local.switchnet.credential-storage", qos: .utility)
    private let keychain = MacOSCredentialKeychain()

    func perform(_ request: StoredCredentialRequest, consent: CredentialStorageConsent) async -> StoredCredentialResult {
        await withCheckedContinuation { continuation in
            queue.async {
                let result: StoredCredentialResult = autoreleasepool {
                    guard !consent.isRevoked else { return .cancelled }
                    switch request {
                    case .list: return keychain.list()
                    case .needingPermission:
                        guard case let .networks(networks) = keychain.list() else { return .unavailable }
                        return .networks(networks.filter { !keychain.isReadableWithoutAsking($0) })
                    case let .verify(network): return keychain.verify(network)
                    case let .remove(network): return keychain.remove(network)
                    case let .importFrom(network, domain):
                        return importCredential(network, domain: domain, consent: consent)
                    case let .storeEntered(network, credential, replacing):
                        return storeEntered(network, credential: credential, replacing: replacing, consent: consent)
                    }
                }
                continuation.resume(returning: result)
            }
        }
    }

    private func validate(_ network: NetworkID) -> StoredCredentialResult? {
        guard AssociationScope.supports(network) else { return .unsupportedNetwork }
        guard let configuration = CWWiFiClient.shared().interface()?.configuration() else {
            return .sourceFailure(.profilesUnavailable)
        }
        guard configuration.networkProfiles.compactMap({ $0 as? CWNetworkProfile }).contains(where: {
            $0.ssidData == network.ssid && $0.security.rawValue == network.security
        }) else { return .unknownNetwork }
        return nil
    }

    private func removeCopy(_ network: NetworkID) -> OSStatus {
        switch keychain.remove(network) {
        case .removed, .absent: errSecSuccess
        case let .storageFailure(status): status
        default: errSecInternalError
        }
    }

    /// Saves a password the user entered. No macOS keychain is read, so no authorization dialog appears.
    private func storeEntered(_ network: NetworkID, credential: EnteredCredential, replacing: Bool,
                              consent: CredentialStorageConsent) -> StoredCredentialResult {
        guard var bytes = credential.consume() else { return .cancelled }
        defer { bytes.withUnsafeMutableBufferPointer { $0.update(repeating: 0) } }
        guard let text = String(bytes: bytes, encoding: .utf8), EnteredCredential.isValidPassphrase(text) else {
            return .invalidPassword
        }
        if let rejection = validate(network) { return rejection }
        let existing = keychain.contains(network)
        if replacing, existing == .alreadyStored {
            guard !consent.isRevoked else { return .cancelled }
            return keychain.update(network, password: Data(bytes))
        }
        guard existing == .absent else { return existing }
        return CredentialStorageCommit.perform(consent: consent, insert: {
            keychain.insert(network, password: Data(bytes))
        }, removeNewCopy: { removeCopy(network) })
    }

    private func importCredential(_ network: NetworkID, domain: CredentialDomain,
                                  consent: CredentialStorageConsent) -> StoredCredentialResult {
        if let rejection = validate(network) { return rejection }
        let existing = keychain.contains(network)
        guard existing == .absent else { return existing }
        guard !consent.isRevoked else { return .cancelled }
        var password: NSString?
        defer { password = nil }
        let status = CWKeychainFindWiFiPassword(domain == .user ? .user : .system, network.ssid, &password)
        guard !consent.isRevoked else { return .cancelled }
        guard status == errSecSuccess else {
            switch status {
            case errSecItemNotFound: return .sourceFailure(.notFound)
            case errSecAuthFailed: return .sourceFailure(.denied)
            case errSecUserCanceled: return .sourceFailure(.cancelled)
            case errSecInteractionNotAllowed: return .sourceFailure(.interactionUnavailable)
            default: return .sourceFailure(.failed(status))
            }
        }
        guard let data = password?.data(using: String.Encoding.utf8.rawValue), !data.isEmpty else {
            return .sourceFailure(.noCredentialReturned)
        }
        if let rejection = validate(network) { return rejection }
        return CredentialStorageCommit.perform(consent: consent, insert: {
            keychain.insert(network, password: data)
        }, removeNewCopy: { removeCopy(network) })
    }
}
#endif
