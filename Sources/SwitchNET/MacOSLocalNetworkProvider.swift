#if os(macOS)
import Darwin
import Foundation
import SwitchNETCore

/// Reads interface addresses with `getifaddrs`. Sends no traffic and needs no permission.
struct MacOSLocalNetworkProvider: LocalNetworkProvider {
    private let queue = DispatchQueue(label: "local.switchnet.local-network", qos: .utility)

    func sample(connected: Bool, interface: String?, hasRouter: Bool) async -> LocalNetworkStatus {
        guard connected, let interface else { return .unavailable }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: LocalNetworkStatus.evaluate(
                    connected: true, addresses: Self.addresses(on: interface), hasRouter: hasRouter))
            }
        }
    }

    /// Returns nil when the interface list couldn't be read.
    static func addresses(on interface: String) -> [LocalNetworkStatus.Address]? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return nil }
        defer { freeifaddrs(interfaces) }
        var result: [LocalNetworkStatus.Address] = []
        var item = interfaces
        while let current = item {
            let entry = current.pointee
            item = entry.ifa_next
            guard String(cString: entry.ifa_name) == interface,
                  entry.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = entry.ifa_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    // s_addr is in network byte order; its in-memory bytes are the dotted-quad order.
                    withUnsafeBytes(of: pointer.pointee.sin_addr.s_addr) { bytes in
                        result.append(.ipv4(bytes[0], bytes[1], bytes[2], bytes[3]))
                    }
                }
            case AF_INET6:
                address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin6_addr) { bytes in
                        result.append(.ipv6(Array(bytes)))
                    }
                }
            default:
                continue
            }
        }
        return result
    }
}
#endif
