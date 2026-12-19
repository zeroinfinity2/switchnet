import Foundation

public struct RecommendationAlertGate: Sendable {
    public static let cooldown: TimeInterval = 30 * 60

    public private(set) var candidate: NetworkID?
    private var lastAlert: Date?

    public init(lastAlert: Date? = nil) { self.lastAlert = lastAlert }

    /// An evidence or RSSI change for the same candidate does not start a new recommendation.
    @discardableResult
    public mutating func observe(_ decision: Decision) -> Bool {
        let previous = candidate
        if case .recommend(let network, _, _) = decision {
            candidate = network
        } else {
            candidate = nil
        }
        return candidate != previous
    }

    public func isReady(at date: Date) -> Bool {
        guard candidate != nil else { return false }
        return lastAlert.map { date.timeIntervalSince($0) >= Self.cooldown } ?? true
    }

    public mutating func markScheduled(at date: Date) { lastAlert = date }
}
