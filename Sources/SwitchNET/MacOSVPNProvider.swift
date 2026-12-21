#if os(macOS)
import Darwin
import Foundation
import SwitchNETCore
import SystemConfiguration

struct MacOSVPNProvider: VPNStatusProvider {
    private let queue = DispatchQueue(label: "local.switchnet.vpn", qos: .utility)

    func sample() async -> VPNStatus {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: Self.readStatus()) }
        }
    }

    static func readStatus() -> VPNStatus {
        var complete = true
        var active = false
        if let prefs = SCPreferencesCreate(nil, "SwitchNET" as CFString, nil),
           let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] {
            for service in services where SCNetworkServiceGetEnabled(service) {
                guard let interface = SCNetworkServiceGetInterface(service) else {
                    complete = false
                    continue
                }
                let type = SCNetworkInterfaceGetInterfaceType(interface) as String?
                let underlying = SCNetworkInterfaceGetInterface(interface)
                    .flatMap { SCNetworkInterfaceGetInterfaceType($0) } as String?
                let vpnService = type == (kSCNetworkInterfaceTypeIPSec as String)
                    || (type == (kSCNetworkInterfaceTypePPP as String) && (underlying == "L2TP" || underlying == "PPTP"))
                guard vpnService else { continue }
                guard let id = SCNetworkServiceGetServiceID(service),
                      let connection = SCNetworkConnectionCreateWithServiceID(nil, id, nil, nil) else {
                    complete = false
                    continue
                }
                switch SCNetworkConnectionGetStatus(connection) {
                case .connected, .connecting, .disconnecting: active = true
                case .invalid: complete = false
                default: break
                }
            }
        } else {
            complete = false
        }

        var interfaces: UnsafeMutablePointer<ifaddrs>?
        var names = Set<String>()
        if getifaddrs(&interfaces) == 0 {
            defer { freeifaddrs(interfaces) }
            var item = interfaces
            while let current = item {
                let entry = current.pointee
                if entry.ifa_flags & UInt32(IFF_UP) != 0 { names.insert(String(cString: entry.ifa_name)) }
                item = entry.ifa_next
            }
        } else {
            complete = false
        }
        let tunnel = names.contains { name in
            VPNStatus.isVPNTunnel(name: name, addresses: MacOSLocalNetworkProvider.addresses(on: name) ?? [])
        }
        return .resolve(activeService: active, tunnelObserved: tunnel, inspectionComplete: complete)
    }
}
#endif
