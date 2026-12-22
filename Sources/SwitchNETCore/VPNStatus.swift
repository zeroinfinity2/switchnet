import Foundation

public protocol VPNStatusProvider: Sendable {
    func sample() async -> VPNStatus
}

public actor MockVPNProvider: VPNStatusProvider {
    private var status: VPNStatus

    public init(status: VPNStatus = .notDetected) { self.status = status }

    public func sample() -> VPNStatus { status }

    public func setStatus(_ status: VPNStatus) { self.status = status }
}

public enum VPNStatus: String, Codable, CaseIterable, Sendable {
    case active, possible, notDetected, unknown

    public var label: String {
        switch self {
        case .active: "VPN service active"
        case .possible: "Possible VPN"
        case .notDetected: "No VPN detected"
        case .unknown: "VPN status unknown"
        }
    }

    /// Shown when the VPN setting pauses recommendations.
    public var pauseExplanation: String {
        switch self {
        case .active: "Recommendations are paused while your VPN is on."
        case .possible: "Recommendations are paused because a VPN may be on."
        case .notDetected, .unknown: "Recommendations are paused because SwitchNET can’t tell whether a VPN is on."
        }
    }

    /// macOS keeps system tunnels (utun0, utun1, …) up with only link-local IPv6 addresses.
    /// A VPN tunnel carries a routable address.
    public static func isVPNTunnel(name: String, addresses: [LocalNetworkStatus.Address]) -> Bool {
        ["utun", "tun", "tap", "ppp", "ipsec"].contains(where: name.hasPrefix) && addresses.contains(where: \.isRoutable)
    }

    public static func resolve(activeService: Bool, tunnelObserved: Bool, inspectionComplete: Bool) -> Self {
        if activeService { return .active }
        if tunnelObserved { return .possible }
        return inspectionComplete ? .notDetected : .unknown
    }
}

public enum VPNBehavior: String, Codable, CaseIterable, Identifiable, Sendable {
    case pauseRecommendations = "Pause recommendations"
    case continueRecommendations = "Continue recommendations"

    public var id: Self { self }

    public func allowsRecommendations(status: VPNStatus) -> Bool {
        self == .continueRecommendations || status == .notDetected
    }
}
