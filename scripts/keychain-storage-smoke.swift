// Compiled and signed by test-keychain-storage.sh. Uses synthetic values only.
import Foundation
import Security
import SwitchNETCore

private enum SmokeFailure: Error { case check(String) }

@main struct KeychainStorageSmoke {
    static func expect(_ condition: Bool, _ stage: String) throws {
        if !condition { throw SmokeFailure.check(stage) }
    }

    static func matches(_ network: NetworkID, service: String, expected: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: StoredCredentialIdentity.account(for: network),
            kSecUseDataProtectionKeychain as String: false,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var value: CFTypeRef?
        defer { value = nil }
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        return status == errSecSuccess && (value as? Data) == expected
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3, args[2].hasPrefix("local.switchnet.testing.saved-wifi."),
              args[2] != StoredCredentialIdentity.service else { throw SmokeFailure.check("test namespace required") }
        let action = args[1], service = args[2]
        let keychain = MacOSCredentialKeychain(service: service)
        let first = NetworkID(ssid: Data([0xff, 0, 65]), security: 4)
        let second = NetworkID(ssid: first.ssid, security: 13)
        let fixture = Data("synthetic-keychain-fixture".utf8)
        let other = Data("different-synthetic-fixture".utf8)

        switch action {
        case "create":
            try expect(keychain.list() == .networks([]), "new namespace")
            try expect(keychain.insert(first, password: fixture) == .stored, "first insert")
            try expect(keychain.insert(second, password: other) == .stored, "security isolation insert")
            try expect(keychain.insert(first, password: other) == .alreadyStored, "duplicate preserved")
            try expect(matches(first, service: service, expected: fixture), "duplicate did not overwrite")
            try expect(keychain.verify(first) == .readable && keychain.verify(first) == .readable, "repeated access")
            print("PASS: synthetic insert, duplicate protection, repeated reads")
        case "blocked":
            // Metadata stays readable; the password must not be, and nothing may ask.
            guard case let .networks(networks) = keychain.list() else { throw SmokeFailure.check("metadata listing after update") }
            try expect(Set(networks) == [first, second], "listing after update")
            try expect(!keychain.isReadableWithoutAsking(first), "a differently signed app needs permission")
            print("PASS: a differently signed app is refused without a prompt")
        case "verify":
            guard case let .networks(networks) = keychain.list() else { throw SmokeFailure.check("metadata listing") }
            try expect(Set(networks) == [first, second], "byte identity and security isolation")
            try expect(matches(first, service: service, expected: fixture), "first persisted value")
            try expect(matches(second, service: service, expected: other), "second persisted value")
            try expect(keychain.verify(first) == .readable, "read after rebuild")
            try expect(keychain.isReadableWithoutAsking(first), "no permission needed after rebuild")
            try expect(keychain.remove(first) == .removed, "remove first")
            try expect(keychain.verify(first) == .absent, "removed copy absent")
            try expect(keychain.verify(second) == .readable, "other security untouched")
            try expect(keychain.remove(second) == .removed, "remove second")
            try expect(keychain.list() == .networks([]), "all fixtures removed")
            #if STORAGE_REBUILT
            print("PASS: reads after rebuild and re-signing, metadata listing, isolated removal, cleanup")
            #else
            throw SmokeFailure.check("rebuilt executable required")
            #endif
        case "cleanup":
            for network in [first, second] {
                let result = keychain.remove(network)
                try expect(result == .removed || result == .absent, "fixture cleanup")
            }
        default: throw SmokeFailure.check("unknown test action")
        }
    }
}
