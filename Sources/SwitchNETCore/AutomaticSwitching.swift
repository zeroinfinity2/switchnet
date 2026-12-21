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
        case .monitorOnly: "Recommends networks. You switch from the menu bar or macOS."
        case .stayConnected: "Switches on its own only when the current connection turns weak."
        case .automatic: "Switches on its own when another saved network is clearly better."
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
        case ineligible(ManualSwitching.Ineligible)

        public var isIneligible: Bool {
            if case .ineligible = self { true } else { false }
        }

        public var explanation: String {
            switch self {
            case .monitorOnly: "Monitor Only: SwitchNET recommends without switching."
            case .paused(nil): "Automatic switching is paused."
            case .paused(let until?): "Automatic switching is paused until \(until.formatted(date: .omitted, time: .shortened))."
            case .noRecommendation: "No recommendation to act on."
            case .upgradeInStayConnected: "Stay Connected switches only when the current connection is weak."
            case .rateLimited(let until): "Too many automatic switches recently. Next allowed at \(until.formatted(date: .omitted, time: .shortened))."
            case .ineligible(let reason): reason.rawValue
            }
        }
    }

    /// At most this many automatic attempts in `window`, successful or not.
    public static let maximumAttempts = 3
    public static let window: Double = 30 * 60

    /// - Parameters:
    ///   - pausedUntil: `.distantFuture` pauses indefinitely; a past date means not paused.
    ///   - attempts: Start times of earlier automatic attempts.
    ///   - eligibility: `ManualSwitching.check` for the candidate, with switching enabled.
    public static func check(mode: SwitchingMode, decision: Decision, currentRSSI: Int?, policy: SwitchingPolicy,
                             pausedUntil: Date?, attempts: [Date], now: Date,
                             eligibility: (NetworkID) -> ManualSwitching.Ineligible?) -> Result<NetworkID, Hold> {
        guard mode != .monitorOnly else { return .failure(.monitorOnly) }
        if let pausedUntil, pausedUntil > now {
            return .failure(.paused(until: pausedUntil == .distantFuture ? nil : pausedUntil))
        }
        guard case .recommend(let candidate, _, _) = decision else { return .failure(.noRecommendation) }
        if mode == .stayConnected {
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
