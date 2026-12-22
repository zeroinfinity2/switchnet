import Foundation

/// Signal strength in words, for people who don't read dBm.
public enum SignalQuality: String, Equatable, Sendable {
    case strong = "Strong"
    case good = "Good"
    case weak = "Weak"
    case veryWeak = "Very weak"

    /// - Parameter weakThreshold: The policy's threshold, so the word agrees with what SwitchNET acts on.
    public init(rssi: Int, weakThreshold: Double) {
        if Double(rssi) < weakThreshold {
            self = Double(rssi) < weakThreshold - 13 ? .veryWeak : .weak
        } else {
            self = rssi >= -55 ? .strong : .good
        }
    }
}

/// What to tell someone whose switch did not work: what happened, then where that leaves them.
/// `AssociationExperimentText` keeps the technical version for the test tools.
public enum SwitchFailureText {
    /// nil when the switch succeeded.
    public static func message(_ outcome: AssociationExperiment.Outcome, network: String) -> String? {
        switch outcome {
        case .accepted: nil
        case .supersededByUser: "Your Mac joined a different network, so SwitchNET stopped switching to \(network)."
        case .connectionChanged: "Didn’t switch to \(network) because your connection changed first. Try again."
        case .busy: "Didn’t switch to \(network) because another switch was in progress."
        case let .failed(failure, recovery):
            "Couldn’t switch to \(network) because \(reason(failure)). \(next(recovery, network: network))"
        }
    }

    /// The macOS error code, for history and support.
    public static func code(_ outcome: AssociationExperiment.Outcome) -> Int? {
        if case .failed(.association(.failed(_, let code)), _) = outcome { code } else { nil }
    }

    /// Returned on macOS 26 for a deliberately wrong password.
    public static func suggestsWrongPassword(_ outcome: AssociationExperiment.Outcome) -> Bool {
        if case .failed(.association(.failed("com.apple.wifi.apple80211API.error", -3925)), _) = outcome { true } else { false }
    }

    private static func reason(_ failure: AssociationExperiment.Failure) -> String {
        switch failure {
        case .association(.networkNotFound): "it’s out of range"
        case .association(.storedCopyUnavailable(nil)): "its password isn’t saved in SwitchNET"
        case .association(.storedCopyUnavailable): "SwitchNET couldn’t read its saved password"
        case .association(.failed("com.apple.wifi.apple80211API.error", -3925)): "the password saved in SwitchNET may be wrong"
        case .association(.failed(NSPOSIXErrorDomain, Int(EBUSY))): "Wi-Fi was busy"
        case .association: "macOS couldn’t join it"
        case .verification: "the connection didn’t finish"
        case .localConfiguration: "it connected but the network isn’t working"
        case .stopped: "it was stopped"
        case .guardrail: "something changed on your Mac, such as sleep or a VPN"
        }
    }

    private static func next(_ recovery: AssociationExperiment.Recovery, network: String) -> String {
        switch recovery {
        case .restored: "You’re back on your previous network."
        case .previousConnectionRetained: "You’re still on your previous network."
        case .restorationFailed, .notReconnected: "Choose a network from the macOS Wi-Fi menu to reconnect."
        case .notAttempted: "Check your connection in the macOS Wi-Fi menu."
        case .leftOnCandidate: "Your Mac is still on \(network). If it isn’t working, choose another network from the macOS Wi-Fi menu."
        }
    }
}

public extension AssociationPreflight.Issue {
    /// Why a switch didn't start, completing "Didn’t switch because …".
    var plainReason: String {
        switch self {
        case .radioUnavailable, .wifiDisabled: "Wi-Fi is off"
        case .permission: "SwitchNET isn’t allowed to see network names"
        case .candidateNotNearby: "it’s out of range right now"
        case .candidateNotSaved: "your Mac no longer has this network saved"
        case .previousNotSaved, .previousNotNearby: "SwitchNET couldn’t find a way back to your current network"
        case .sameNetwork: "you’re already on it"
        case .excluded: "one of these networks is excluded in Settings"
        case .differentUse: "one of these networks is marked Local only"
        case .vpn: "a VPN is on, or may be"
        case .adminUnknown, .adminRequired: "this Mac needs an administrator to change networks"
        case .securityScope: "SwitchNET doesn’t support one of these networks’ security types yet"
        case .profilesUnavailable, .currentIdentity, .connectionChanged: "Wi-Fi wasn’t ready. Try again in a moment"
        }
    }
}

public extension OptimizationProfile {
    /// Raw values are saved settings, so the names people see are separate.
    var title: String {
        switch self {
        case .balanced: "Balanced"
        case .bandwidth: "Speed"
        case .latency: "Quick response"
        case .reliability: "Steady signal"
        }
    }

    var summary: String {
        switch self {
        case .balanced: "Weighs speed, response time and signal together. Best for most people."
        case .bandwidth: "Prefers the network with the fastest Wi-Fi. Good for streaming and downloads."
        case .latency: "Prefers the network that responds fastest. Good for calls and games."
        case .reliability: "Prefers the network whose signal changes least. Good if your connection often drops."
        }
    }
}

public extension VPNBehavior {
    var title: String {
        switch self {
        case .pauseRecommendations: "Pause recommendations"
        case .continueRecommendations: "Keep recommending"
        }
    }
}

public extension LocalNetworkStatus {
    /// The status without networking terms. `label` keeps the details.
    var title: String {
        switch state {
        case .configured: "Working"
        case .noRouter: "This network only, no internet"
        case .selfAssigned: "Connected, but not working"
        case .noAddress: "Connected, but not ready yet"
        case .unavailable: "Not connected"
        }
    }
}

public extension CandidatePerformance.Potential {
    var speedTitle: String {
        switch self {
        case .limited: "Slow"
        case .moderate: "Medium"
        case .strong: "Fast"
        }
    }
}

public extension ConnectivityCheck {
    var plainSummary: String {
        let time = milliseconds.map { " in \($0) ms" } ?? ""
        let device = target == .gateway ? "Your router" : "The website"
        switch outcome {
        // A refused port still proves the router answered.
        case .connected, .portRefused: return "\(device) responded\(time)."
        case .httpStatus(let status):
            return status < 400 ? "The website responded\(time)." : "The website responded with an error (\(status))."
        case .timedOut, .failed: return "\(device) didn’t respond."
        case .noGateway: return "No router was found on this network."
        case .localNetworkDenied: return "macOS is blocking SwitchNET from reaching your router."
        case .cancelled: return "The check was cancelled."
        }
    }
}

public extension ConnectionHistory.Event {
    /// Routine detail that helps with troubleshooting but hides the events people look for.
    var isTechnical: Bool {
        switch kind {
        case .routeAvailable, .routeUnavailable, .waiting, .stayed, .evaluating, .scanRecovered, .associationExperiment, .connectivityCheck: true
        case .localNetworkChanged: localNetwork?.isDegraded != true
        case .connected, .disconnected, .sleep, .wake, .scanFailed, .recommended, .vpnChanged, .manualSwitch,
             .automaticSwitch, .switchingModeChanged: false
        }
    }
}
