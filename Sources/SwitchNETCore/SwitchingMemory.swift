import Foundation

/// What SwitchNET remembers between decisions: its own switches, the user's, and answers about hotspots.
/// Kept until the app quits.
public struct SwitchingMemory: Sendable {
    /// Leaving a network this soon after SwitchNET picked it means it didn't work out, for example because it
    /// has no internet, which SwitchNET doesn't check.
    static let trial: Double = 10 * 60
    static let avoidance: Double = 24 * 60 * 60

    /// Start times of automatic attempts that still count toward the limit.
    public private(set) var attempts: [Date] = []
    /// When the network last changed outside SwitchNET (the user in macOS, or macOS on its own) or by a Switch button.
    public private(set) var userChoiceAt: Date?
    /// Networks SwitchNET won't suggest or join by itself until the date.
    public private(set) var avoidedUntil: [NetworkID: Date] = [:]
    /// The last connected network, to notice changes SwitchNET did not make.
    private var lastNetwork: NetworkID?
    /// The network SwitchNET's last join left the Mac on, so that change isn't taken as the user's.
    private var ownJoin: NetworkID?
    private var automaticJoin: (network: NetworkID, date: Date)?
    private var declinedHotspots: [NetworkID: Date] = [:]
    private var askedHotspots: [NetworkID: Date] = [:]

    public init() {}

    /// Records the current connection. A move SwitchNET did not make counts as the user's, including macOS joining
    /// another network after a drop. Reconnecting to the same network after a drop or wake does not.
    /// - Returns: A network SwitchNET now avoids because it was left soon after an automatic switch.
    public mutating func connected(to network: NetworkID, at date: Date) -> NetworkID? {
        guard network != lastNetwork else { return nil }
        defer {
            lastNetwork = network
            ownJoin = nil
        }
        guard let lastNetwork, network != ownJoin else { return nil }
        return userMoved(from: lastNetwork, to: network, at: date)
    }

    /// Records a finished switch.
    /// - Returns: A network SwitchNET now avoids because it was left soon after an automatic switch.
    public mutating func switchFinished(to candidate: NetworkID, from previous: NetworkID?, accepted: Bool,
                                        automatic: Bool, at date: Date) -> NetworkID? {
        ownJoin = accepted ? candidate : previous
        if automatic {
            attempts = attempts.filter { date.timeIntervalSince($0) < AutomaticSwitching.window } + [date]
            if accepted { automaticJoin = (candidate, date) }
            return nil
        }
        return accepted ? userMoved(from: previous ?? lastNetwork, to: candidate, at: date) : nil
    }

    private mutating func userMoved(from left: NetworkID?, to network: NetworkID, at date: Date) -> NetworkID? {
        userChoiceAt = date
        // Choosing a network again is a reason to trust it again.
        avoidedUntil[network] = nil
        guard let join = automaticJoin, join.network == left else { return nil }
        automaticJoin = nil
        guard date.timeIntervalSince(join.date) < Self.trial else { return nil }
        avoidedUntil[join.network] = date.addingTimeInterval(Self.avoidance)
        return join.network
    }

    /// The hotspot to offer in the menu, if any.
    public func hotspotOffer(for decision: Decision, hotspots: Set<NetworkID>, now: Date) -> NetworkID? {
        HotspotOffer.candidate(for: decision, hotspots: hotspots, declined: declinedHotspots, now: now)
    }

    public mutating func declineHotspot(_ network: NetworkID, at date: Date) { declinedHotspots[network] = date }

    /// Whether to send a notification about an offer. A signal hovering around the weak threshold makes and
    /// withdraws the same offer every few minutes, so an ignored question isn't repeated for a while either.
    public mutating func shouldNotify(aboutHotspot network: NetworkID, at date: Date) -> Bool {
        if let asked = askedHotspots[network], date.timeIntervalSince(asked) < HotspotOffer.declineHold { return false }
        askedHotspots[network] = date
        return true
    }
}
