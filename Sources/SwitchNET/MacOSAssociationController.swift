#if os(macOS)
import CoreWLAN
import Foundation
import Network
import SwitchNETCore

/// Joins one network through CoreWLAN's public API on a dedicated serial worker.
/// `associate(to:password:)` blocks until macOS finishes; it cannot be cancelled.
struct MacOSAssociationController: AssociationController {
    private let queue = DispatchQueue(label: "local.switchnet.association", qos: .userInitiated)
    private let keychain = MacOSCredentialKeychain()
    private let localProvider = MacOSLocalNetworkProvider()
    static let restartGuard = WiFiRestartGuard()

    func associate(to target: NetworkID, using source: AssociationCredentialSource) async -> AssociationAttempt {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: autoreleasepool { Self.associate(target, source: source, keychain: keychain) })
            }
        }
    }

    func link() async -> Link {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: MacOSWiFiProvider.readLink()) }
        }
    }

    func localNetwork() async -> LocalNetworkStatus {
        let interface = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: CWWiFiClient.shared().interface()?.interfaceName) }
        }
        let connected = await link().state == .connected
        return await localProvider.sample(connected: connected, interface: interface, hasRouter: await Self.hasRouter())
    }

    func restartWiFi() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard Self.restartGuard.begin() else { return continuation.resume(returning: false) }
                defer { Self.restartGuard.end() }
                // If Wi-Fi is already off, the user turned it off. Leave it off.
                guard let interface = CWWiFiClient.shared().interface(), interface.powerOn(),
                      (try? interface.setPower(false)) != nil else { return continuation.resume(returning: false) }
                // Never leave Wi-Fi off because one call failed.
                for _ in 0..<5 {
                    Thread.sleep(forTimeInterval: 2)
                    if (try? interface.setPower(true)) != nil { return continuation.resume(returning: true) }
                }
                continuation.resume(returning: false)
            }
        }
    }

    private static func associate(_ target: NetworkID, source: AssociationCredentialSource,
                                  keychain: MacOSCredentialKeychain) -> AssociationAttempt {
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else {
            return .failed(domain: "SwitchNET", code: 1)
        }
        let security = CWSecurity(rawValue: target.security) ?? .unknown
        func match(_ networks: Set<CWNetwork>?) -> CWNetwork? {
            // Strongest matching BSSID; BSSID targeting stays out of scope until it has hardware evidence.
            networks?.filter { $0.ssidData == target.ssid && $0.supportsSecurity(security) }
                .max { $0.rssiValue < $1.rssiValue }
        }
        // Prefer the results of the readiness scan. Joining straight after a scan returned EBUSY
        // on the development Mac, so a fresh scan is followed by a pause.
        let network: CWNetwork
        if let cached = match(interface.cachedScanResults()) {
            network = cached
        } else {
            do {
                guard let scanned = match(try interface.scanForNetworks(withSSID: target.ssid)) else { return .networkNotFound }
                network = scanned
            } catch let error as NSError {
                return .failed(domain: error.domain, code: error.code)
            }
            Thread.sleep(forTimeInterval: 2)
        }

        func join(_ password: String?) -> AssociationAttempt {
            do {
                try interface.associate(to: network, password: password)
                return .requested
            } catch let error as NSError {
                return .failed(domain: error.domain, code: error.code)
            }
        }

        switch source {
        case .systemManaged:
            return join(nil)
        case .storedCopy:
            return keychain.withPassword(target) { result in
                switch result {
                case .success(let password): join(password)
                case .failure(let error):
                    .storedCopyUnavailable(error.status == errSecItemNotFound ? nil : error.status)
                }
            }
        }
    }

    private static func hasRouter() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
            let once = OnceFlag()
            monitor.pathUpdateHandler = { path in
                guard once.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: !path.gateways.isEmpty)
            }
            monitor.start(queue: DispatchQueue(label: "local.switchnet.association-path"))
        }
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool { lock.withLock { defer { claimed = true }; return !claimed } }
}
#endif
