#if os(macOS)
import Foundation
import Security
import SwitchNETCore

/// Synchronous primitive used only on a dedicated worker queue, never by UI or monitoring.
struct MacOSCredentialKeychain {
    let service: String

    init(service: String = StoredCredentialIdentity.service) { self.service = service }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecUseDataProtectionKeychain as String: false]
    }

    private func query(_ network: NetworkID) -> [String: Any] {
        var query = baseQuery
        query[kSecAttrAccount as String] = StoredCredentialIdentity.account(for: network)
        return query
    }

    func list() -> StoredCredentialResult {
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return .networks([]) }
        guard status == errSecSuccess else { return .storageFailure(status) }
        guard let items = result as? [[String: Any]] else { return .storageFailure(errSecDecode) }
        let networks = Set(items.compactMap { item -> NetworkID? in
            guard let account = item[kSecAttrAccount as String] as? String else { return nil }
            return StoredCredentialIdentity.network(for: account)
        })
        return .networks(networks.sorted { StoredCredentialIdentity.account(for: $0) < StoredCredentialIdentity.account(for: $1) })
    }

    func contains(_ network: NetworkID) -> StoredCredentialResult {
        var query = query(network)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        switch status {
        case errSecSuccess: return .alreadyStored
        case errSecItemNotFound: return .absent
        default: return .storageFailure(status)
        }
    }

    func insert(_ network: NetworkID, password: Data) -> StoredCredentialResult {
        var attributes = query(network)
        attributes[kSecAttrLabel as String] = "SwitchNET saved Wi-Fi credential"
        attributes[kSecValueData as String] = password
        // SecItemAdd uses the user's default file-based keychain (normally login).
        // Default ACLs trust the creating app. Do not modify the original Wi-Fi item's ACL.
        let status = SecItemAdd(attributes as CFDictionary, nil)
        switch status {
        case errSecSuccess: return .stored
        case errSecDuplicateItem: return .alreadyStored
        default: return .storageFailure(status)
        }
    }

    func verify(_ network: NetworkID) -> StoredCredentialResult {
        autoreleasepool {
            var query = query(network)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            defer { result = nil }
            if status == errSecItemNotFound { return .absent }
            guard status == errSecSuccess else { return .storageFailure(status) }
            guard result is Data else { return .storageFailure(errSecDecode) }
            return .readable
        }
    }

    func remove(_ network: NetworkID) -> StoredCredentialResult {
        let status = SecItemDelete(query(network) as CFDictionary)
        switch status {
        case errSecSuccess: return .removed
        case errSecItemNotFound: return .absent
        default: return .storageFailure(status)
        }
    }
}
#endif
