import Foundation

/// Security types the verified join path covers: WPA/WPA2, WPA2 and WPA2/WPA3 Personal profiles,
/// which all take a passphrase. CoreWLAN raw values.
public enum AssociationScope {
    public static let securityTypes: Set<Int> = [3, 4, 13]

    public static func supports(_ network: NetworkID) -> Bool { securityTypes.contains(network.security) }
}

/// Whether the user can switch to a recommended network from the menu bar.
/// Joins need a SwitchNET stored copy: macOS does not hand its saved password to the public API.
public enum ManualSwitching {
    public enum Ineligible: String, Equatable, Sendable {
        case disabled = "Switch buttons are turned off in Settings › Switching."
        case notConnected = "Connect to a saved network first."
        case alreadyConnected = "Already connected to this network."
        case candidateCopy = "Add this network’s password so SwitchNET can switch to it."
        case previousCopy = "Add your current network’s password too, so SwitchNET can go back if a switch fails."
        case security = "SwitchNET can’t switch between these types of networks yet."
        case excluded = "You excluded this network in Settings › Networks."
        case vpn = "SwitchNET can’t switch while a VPN is on, or may be."
        case permission = "macOS needs your OK before SwitchNET can use your saved passwords, usually after an update. Allow it in Settings › Passwords."
        case busy = "SwitchNET is busy. Try again in a moment."
    }

    /// - Parameter requiresPreviousCopy: False only for a switch the user clicks. Without the current network's copy,
    ///   a failed switch relies on macOS to reconnect, so automatic switching always requires it.
    /// - Parameter needingPermission: Networks whose copy macOS won't release without asking. Automatic switching passes
    ///   them, so it never waits on a question nobody may be there to answer.
    public static func check(enabled: Bool, previous: NetworkID?, candidate: NetworkID, stored: Set<NetworkID>,
                             policy: SwitchingPolicy, vpnStatus: VPNStatus, busy: Bool,
                             disconnected: Bool = false, requiresPreviousCopy: Bool = true,
                             needingPermission: Set<NetworkID> = []) -> Ineligible? {
        guard enabled else { return .disabled }
        // A join from a disconnected Wi-Fi interface has nothing to restore, so needs no previous copy.
        guard previous != nil || disconnected else { return .notConnected }
        guard previous != candidate else { return .alreadyConnected }
        guard !policy.excluded.contains(candidate) else { return .excluded }
        guard AssociationScope.supports(candidate), previous.map(AssociationScope.supports) ?? true else { return .security }
        guard stored.contains(candidate) else { return .candidateCopy }
        guard !requiresPreviousCopy || previous.map(stored.contains) ?? true else { return .previousCopy }
        guard needingPermission.isDisjoint(with: [candidate, previous].compactMap { $0 }) else { return .permission }
        guard vpnStatus == .notDetected else { return .vpn }
        guard !busy else { return .busy }
        return nil
    }
}
