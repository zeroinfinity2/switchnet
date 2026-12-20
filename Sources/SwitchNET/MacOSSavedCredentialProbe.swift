#if os(macOS)
import CoreWLAN
import Foundation
import Security
import SwitchNETCore

struct MacOSSavedCredentialProbe: SavedCredentialProbe {
    // Authorization can wait for user interaction. Keep it off both the UI and monitoring queues.
    private let queue = DispatchQueue(label: "local.switchnet.credential-access", qos: .utility)

    static func supports(_ network: NetworkID) -> Bool {
        switch CWSecurity(rawValue: network.security) {
        case .wpaPersonal, .wpaPersonalMixed, .wpa2Personal, .personal, .wpa3Personal, .wpa3Transition: true
        default: false
        }
    }

    func check(network: NetworkID, domain: CredentialDomain) async -> CredentialAccessResult {
        await withCheckedContinuation { continuation in
            queue.async {
                let result: CredentialAccessResult = autoreleasepool {
                    guard Self.supports(network) else { return .unsupportedNetwork }
                    guard let configuration = CWWiFiClient.shared().interface()?.configuration() else {
                        return .profilesUnavailable
                    }
                    let profiles = configuration.networkProfiles.compactMap { $0 as? CWNetworkProfile }
                    guard profiles.contains(where: {
                        $0.ssidData == network.ssid && $0.security.rawValue == network.security
                    }) else { return .unknownNetwork }
                    var password: NSString?
                    let status = CWKeychainFindWiFiPassword(domain == .user ? .user : .system,
                                                           network.ssid, &password)
                    let returnedCredential = password != nil
                    password = nil
                    // Only status and presence leave the autorelease pool. Never format a keychain error.
                    switch status {
                    case errSecSuccess: return returnedCredential ? .available : .noCredentialReturned
                    case errSecItemNotFound: return .notFound
                    case errSecAuthFailed: return .denied
                    case errSecUserCanceled: return .cancelled
                    case errSecInteractionNotAllowed: return .interactionUnavailable
                    default: return .failed(status)
                    }
                }
                continuation.resume(returning: result)
            }
        }
    }
}
#endif
