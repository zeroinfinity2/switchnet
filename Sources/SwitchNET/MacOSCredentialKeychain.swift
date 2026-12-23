#if os(macOS)
import Foundation
import Security
import SwitchNETCore

struct OSStatusError: Error { let status: OSStatus }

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

    /// Changes only the password of an existing copy. The old one stays if this fails.
    func update(_ network: NetworkID, password: Data) -> StoredCredentialResult {
        let status = SecItemUpdate(query(network) as CFDictionary, [kSecValueData as String: password] as CFDictionary)
        switch status {
        case errSecSuccess: return .stored
        case errSecItemNotFound: return .absent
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

    /// Whether macOS releases the copy without asking the user. It asks when the app's signature changed, which every
    /// ad hoc signed update does, and when the keychain is locked.
    func isReadableWithoutAsking(_ network: NetworkID) -> Bool {
        // SecItem has no per-call equivalent for file-based keychains. This covers the whole process, so keep it brief.
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return verify(network) == .readable
    }

    /// Only the association worker calls this, inside its own autorelease pool.
    /// The password never leaves that worker.
    func withPassword<T>(_ network: NetworkID, _ body: (Result<String, OSStatusError>) -> T) -> T {
        autoreleasepool {
            var query = query(network)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            defer { result = nil }
            guard status == errSecSuccess else { return body(.failure(OSStatusError(status: status))) }
            guard let data = result as? Data, let password = String(data: data, encoding: .utf8), !password.isEmpty else {
                return body(.failure(OSStatusError(status: errSecDecode)))
            }
            return body(.success(password))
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
