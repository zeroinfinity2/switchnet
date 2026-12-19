import Foundation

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
