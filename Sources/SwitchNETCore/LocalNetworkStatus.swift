import Foundation

/// Passive IP configuration of the Wi-Fi interface, measured separately from gateway service and internet checks.
/// Stores only address families, never the addresses themselves.
public struct LocalNetworkStatus: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// A routable address and a default router on the Wi-Fi interface.
        case configured
        /// A routable address without a router. Static or local-only networks can work this way.
        case noRouter
        /// Only link-local addresses, typically after DHCP failed.
        case selfAssigned
        /// The interface has no IP address.
        case noAddress
        /// Wi-Fi isn't connected or the interface couldn't be read.
        case unavailable
    }

    public enum Address: Equatable, Sendable {
        case ipv4(UInt8, UInt8, UInt8, UInt8)
        case ipv6([UInt8])

        /// Excludes unspecified, loopback and link-local addresses.
        public var isRoutable: Bool {
            switch self {
            case .ipv4(let a, let b, let c, let d):
                if a == 0 && b == 0 && c == 0 && d == 0 { return false }
                if a == 127 { return false }
                return !(a == 169 && b == 254)
            case .ipv6(let bytes):
                guard bytes.count == 16 else { return false }
                if bytes.allSatisfy({ $0 == 0 }) { return false }
                if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return false }
                return !(bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80)
            }
        }

        var isIPv4: Bool {
            if case .ipv4 = self { return true }
            return false
        }
    }

    public let state: State
    public let ipv4: Bool
    public let ipv6: Bool

    public init(state: State, ipv4: Bool = false, ipv6: Bool = false) {
        self.state = state
        self.ipv4 = ipv4
        self.ipv6 = ipv6
    }

    public static let unavailable = LocalNetworkStatus(state: .unavailable)

    public static func evaluate(connected: Bool, addresses: [Address]?, hasRouter: Bool) -> Self {
        guard connected, let addresses else { return .unavailable }
        let routable = addresses.filter(\.isRoutable)
        let ipv4 = routable.contains(where: \.isIPv4)
        let ipv6 = routable.contains { !$0.isIPv4 }
        if addresses.isEmpty { return LocalNetworkStatus(state: .noAddress) }
        if routable.isEmpty { return LocalNetworkStatus(state: .selfAssigned) }
        return LocalNetworkStatus(state: hasRouter ? .configured : .noRouter, ipv4: ipv4, ipv6: ipv6)
    }

    public var label: String {
        switch state {
        case .configured: "IP address and router configured\(families)"
        case .noRouter: "IP address configured without a router\(families)"
        case .selfAssigned: "Self-assigned address only"
        case .noAddress: "No IP address"
        case .unavailable: "Unavailable"
        }
    }

    public var explanation: String? {
        switch state {
        case .configured: nil
        case .noRouter: "Local devices may be reachable, but traffic beyond this network has no route."
        case .selfAssigned: "The network didn’t assign an address. Check the router’s DHCP service."
        case .noAddress: "Wi-Fi is associated but has no IP configuration yet."
        case .unavailable: nil
        }
    }

    /// Local health problems that remain meaningful even when internet checks fail or are disabled.
    public var isDegraded: Bool { state == .selfAssigned || state == .noAddress }

    private var families: String {
        switch (ipv4, ipv6) {
        case (true, true): " (IPv4 and IPv6)"
        case (true, false): " (IPv4)"
        case (false, true): " (IPv6)"
        case (false, false): ""
        }
    }
}

public protocol LocalNetworkProvider: Sendable {
    /// `interface` is the BSD name of the Wi-Fi interface reported by the route monitor.
    func sample(connected: Bool, interface: String?, hasRouter: Bool) async -> LocalNetworkStatus
}

public struct MockLocalNetworkProvider: LocalNetworkProvider {
    public let status: LocalNetworkStatus.State

    public init(status: LocalNetworkStatus.State = .configured) { self.status = status }

    public func sample(connected: Bool, interface: String?, hasRouter: Bool) async -> LocalNetworkStatus {
        guard connected else { return .unavailable }
        switch status {
        case .configured, .noRouter: return LocalNetworkStatus(state: status, ipv4: true)
        default: return LocalNetworkStatus(state: status)
        }
    }
}

/// Opt-in, periodic gateway and HTTPS checks. Off by default.
public struct AutomaticChecks: Codable, Equatable, Sendable {
    public static let intervals: [Int] = [5, 15, 30, 60]
    public static let settlingPeriod: TimeInterval = 30

    public var enabled = false
    public var intervalMinutes = 15
    public var gatewayPort: UInt16 = 443
    /// Validated with `ConnectivityCheck.endpointURL(from:)` before use. Empty skips the HTTPS check.
    public var endpoint = ""

    public init() {}

    public var interval: TimeInterval { TimeInterval(max(intervalMinutes, 1) * 60) }
    public var endpointURL: URL? { ConnectivityCheck.endpointURL(from: endpoint) }
}

/// Decides when the next automatic check is due. A network change, wake or VPN transition restarts the schedule
/// with a settling period so the first check doesn't race connection setup.
public struct AutomaticCheckSchedule: Equatable, Sendable {
    public private(set) var lastRun: Date?
    public private(set) var settledAfter: Date?

    public init() {}

    public mutating func restart(at date: Date) {
        lastRun = nil
        settledAfter = date.addingTimeInterval(AutomaticChecks.settlingPeriod)
    }

    public mutating func recordRun(at date: Date) { lastRun = date }

    public func isDue(at date: Date, settings: AutomaticChecks, eligible: Bool) -> Bool {
        guard settings.enabled, eligible else { return false }
        if let settledAfter, date < settledAfter { return false }
        guard let lastRun else { return true }
        return date.timeIntervalSince(lastRun) >= settings.interval
    }
}

/// Automatic checks add a history event only when a target's outcome category changes,
/// so routine results don't push other events out of the bounded history.
public struct AutomaticCheckChangeFilter: Sendable {
    private var last: [ConnectivityCheck.Target: Category] = [:]

    private enum Category: Equatable {
        case connected, refused, http(Int), timedOut, noGateway, denied, failed
    }

    public init() {}

    public mutating func shouldRecord(_ check: ConnectivityCheck) -> Bool {
        let category: Category
        switch check.outcome {
        case .connected: category = .connected
        case .portRefused: category = .refused
        case .httpStatus(let status): category = .http(status / 100)
        case .timedOut: category = .timedOut
        case .noGateway: category = .noGateway
        case .localNetworkDenied: category = .denied
        case .failed: category = .failed
        case .cancelled: return false
        }
        defer { last[check.target] = category }
        return last[check.target] != category
    }

    public mutating func reset() { last = [:] }
}
