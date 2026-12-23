import Foundation

/// How far SwitchNET may act on its own recommendations.
public enum SwitchingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Recommends only. The installation default.
    case monitorOnly = "Monitor Only"
    /// Switches on its own only to recover from a weak connection, never for a speed upgrade.
    case stayConnected = "Stay Connected"
    /// Switches on its own whenever it would recommend, including speed upgrades.
    case automatic = "Automatic"

    public var id: Self { self }

    public var summary: String {
        switch self {
        case .monitorOnly: "Tells you when a better network is nearby. You decide whether to switch."
        case .stayConnected: "Switches for you when your connection turns weak, or when saved Wi-Fi can replace a personal hotspot."
        case .automatic: "Switches for you whenever another saved network is clearly better."
        }
    }
}

/// Whether an automatic switch may start now. Joins use the same stored-copy path as manual switching.
public enum AutomaticSwitching {
    public enum Hold: Error, Equatable, Sendable {
        case monitorOnly
        case paused(until: Date?)
        case noRecommendation
        case upgradeInStayConnected
        case rateLimited(until: Date)
        case userChoice(until: Date)
        case hotspot
        case disconnected
        case ineligible(ManualSwitching.Ineligible)

        /// A manual switch explains the same obstacle, except that it can ask for Keychain permission itself.
        public var isIneligible: Bool {
            if case .ineligible(let reason) = self { reason != .permission } else { false }
        }

        public var explanation: String {
            switch self {
            case .monitorOnly: "Monitor Only: SwitchNET recommends without switching."
            case .paused(nil): "Automatic switching is paused."
            case .paused(let until?): "Automatic switching is paused until \(until.formatted(date: .omitted, time: .shortened))."
            case .noRecommendation: "No recommendation to act on."
            case .upgradeInStayConnected: "Stay Connected switches only when the current connection is weak."
            case .rateLimited(let until): "SwitchNET has switched several times recently. It can switch again at \(until.formatted(date: .omitted, time: .shortened))."
            case .userChoice(let until): "Your network just changed, so SwitchNET won’t switch until \(until.formatted(date: .omitted, time: .shortened))."
            case .hotspot: "SwitchNET asks before joining a personal hotspot."
            case .disconnected: "You’re not connected. macOS usually reconnects by itself, or you can choose a network."
            case .ineligible(let reason): reason.rawValue
            }
        }
    }

    /// At most this many automatic attempts in `window`, successful or not.
    public static let maximumAttempts = 3
    public static let window: Double = 30 * 60
    /// How long a network change made outside SwitchNET holds off automatic switching.
    public static let userChoiceHold: Double = 5 * 60

    /// - Parameters:
    ///   - pausedUntil: `.distantFuture` pauses indefinitely; a past date means not paused.
    ///   - attempts: Start times of earlier automatic attempts.
    ///   - userChoiceAt: When the network last changed outside SwitchNET, or by a Switch button.
    ///   - hotspots: Networks last seen advertising a phone hotspot. Never joined automatically.
    ///   - connected: Reconnecting after a lost connection is left to macOS.
    ///   - eligibility: `ManualSwitching.check` for the candidate, with switching enabled.
    public static func check(mode: SwitchingMode, decision: Decision, currentRSSI: Int?, policy: SwitchingPolicy,
                             pausedUntil: Date?, attempts: [Date], userChoiceAt: Date? = nil,
                             hotspots: Set<NetworkID> = [], connected: Bool = true, now: Date,
                             eligibility: (NetworkID) -> ManualSwitching.Ineligible?) -> Result<NetworkID, Hold> {
        guard mode != .monitorOnly else { return .failure(.monitorOnly) }
        if let pausedUntil, pausedUntil > now {
            return .failure(.paused(until: pausedUntil == .distantFuture ? nil : pausedUntil))
        }
        guard case .recommend(let candidate, _, let basis) = decision else { return .failure(.noRecommendation) }
        guard !hotspots.contains(candidate) else { return .failure(.hotspot) }
        guard connected else { return .failure(.disconnected) }
        if let userChoiceAt, now.timeIntervalSince(userChoiceAt) < userChoiceHold {
            return .failure(.userChoice(until: userChoiceAt.addingTimeInterval(userChoiceHold)))
        }
        // Leaving a hotspot for regular Wi-Fi keeps you connected and saves cellular data, so both modes act on it.
        if mode == .stayConnected, basis != .leaveHotspot {
            guard let currentRSSI, Double(currentRSSI) < policy.weakThreshold else {
                return .failure(.upgradeInStayConnected)
            }
        }
        let recent = attempts.filter { now.timeIntervalSince($0) < window }.sorted()
        if recent.count >= maximumAttempts, let oldest = recent.first {
            return .failure(.rateLimited(until: oldest.addingTimeInterval(window)))
        }
        if let reason = eligibility(candidate) { return .failure(.ineligible(reason)) }
        return .success(candidate)
    }
}
