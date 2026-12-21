import Foundation

/// Observational prerequisites for planning an initial two-network hardware test.
/// Passing these checks never authorizes association or establishes credential access.
public struct AssociationPreflight: Sendable {
    public enum Issue: String, CaseIterable, Sendable {
        case radioUnavailable = "Wi-Fi interface unavailable"
        case wifiDisabled = "Wi-Fi is off"
        case permission = "Wi-Fi identification permission needed"
        case profilesUnavailable = "Saved profiles or scan unavailable"
        case currentIdentity = "Current connection cannot be identified"
        case connectionChanged = "Connection changed during inspection"
        case previousNotSaved = "Previous connection is not a saved profile"
        case previousNotNearby = "Previous network is absent from the scan"
        case candidateNotSaved = "Candidate is not a saved profile"
        case candidateNotNearby = "Candidate is absent from the scan"
        case sameNetwork = "Choose a different saved network"
        case excluded = "Selected pair includes an excluded network"
        case differentUse = "Selected networks have different uses"
        case vpn = "Resolve VPN activity or uncertainty before a hardware test"
        case adminUnknown = "Association administration policy unavailable"
        case adminRequired = "Administrator authorization needs a separate test plan"
        case securityScope = "Initial test plan requires WPA2, WPA/WPA2 or WPA2/WPA3 Personal profiles"
    }

    public let issues: [Issue]
    public let observedAt: Date
    /// When the candidate is missing: how the raw scan saw its SSID, without identifiers.
    public var candidateScanNote: String?

    public init(link: Link, scan: Scan?, candidate: NetworkID, locationAuthorized: Bool,
                connectionUnchanged: Bool, administratorRequired: Bool?,
                supportedTestNetworks: Set<NetworkID>, policy: SwitchingPolicy,
                vpnStatus: VPNStatus, allowDisconnected: Bool = false, observedAt: Date = .now) {
        let joinsFromDisconnected = allowDisconnected && link.state == .disconnected
        var issues: [Issue] = []
        if link.state == .unavailable { issues.append(.radioUnavailable) }
        if link.state == .disabled { issues.append(.wifiDisabled) }
        if !locationAuthorized { issues.append(.permission) }
        if !connectionUnchanged { issues.append(.connectionChanged) }
        if !joinsFromDisconnected, link.state != .connected || link.network == nil { issues.append(.currentIdentity) }
        if let scan {
            let nearby = Set(scan.nearby.map(\.network))
            if !scan.known.contains(candidate) { issues.append(.candidateNotSaved) }
            if !nearby.contains(candidate) { issues.append(.candidateNotNearby) }
            if let previous = link.network {
                if previous == candidate { issues.append(.sameNetwork) }
                if !scan.known.contains(previous) { issues.append(.previousNotSaved) }
                if !nearby.contains(previous) { issues.append(.previousNotNearby) }
            }
        } else { issues.append(.profilesUnavailable) }
        if policy.excluded.contains(candidate) || link.network.map({ policy.excluded.contains($0) }) == true {
            issues.append(.excluded)
        }
        if let previous = link.network,
           policy.preference(for: previous).purpose != policy.preference(for: candidate).purpose {
            issues.append(.differentUse)
        }
        // The initial hardware plan is deliberately stricter than recommendation preferences.
        if vpnStatus != .notDetected { issues.append(.vpn) }
        switch administratorRequired {
        case true: issues.append(.adminRequired)
        case nil: issues.append(.adminUnknown)
        default: break
        }
        if !supportedTestNetworks.contains(candidate)
            || (!joinsFromDisconnected && link.network.map({ !supportedTestNetworks.contains($0) }) != false) {
            issues.append(.securityScope)
        }
        self.issues = issues
        self.observedAt = observedAt
    }
}
