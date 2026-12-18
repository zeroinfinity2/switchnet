import Foundation

public enum PerformanceEvidence<Value: Equatable & Sendable>: Equatable, Sendable {
    public enum Scope: String, Equatable, Sendable {
        case ssid = "SSID"
        case bssid = "Access point"
    }

    public enum Confidence: String, Equatable, Sendable {
        case low = "Low confidence"
        case moderate = "Moderate confidence"
    }

    case measured(Value)
    case historical(Value, scope: Scope, samples: Int, lastObserved: Date)
    case estimated(Value, confidence: Confidence)
    case unknown
}

public struct PerformanceProfiles: Codable, Equatable, Sendable {
    public struct Observations: Codable, Equatable, Sendable {
        public private(set) var typicalValue: Double
        public private(set) var count: Int
        public private(set) var lastObserved: Date

        fileprivate init(_ value: Double, date: Date) {
            typicalValue = value
            count = 1
            lastObserved = date
        }

        fileprivate mutating func record(_ value: Double, date: Date) {
            if date < lastObserved {
                self = Self(value, date: date)
                return
            }
            // A bounded prior lets quality changes replace older observations.
            typicalValue += (value - typicalValue) / Double(min(count, 12) + 1)
            count += 1
            lastObserved = date
        }
    }

    public struct Profile: Codable, Equatable, Sendable {
        public private(set) var phyRate: Observations?
        public private(set) var rssi: Observations?
        public private(set) var snr: Observations?
        public private(set) var lastSeen: Date

        fileprivate init(date: Date) { lastSeen = date }

        fileprivate mutating func record(_ link: Link, date: Date) {
            Self.update(&phyRate, value: link.rate.flatMap { $0 > 0 ? $0 : nil }, date: date)
            Self.update(&rssi, value: link.signal.rssi.map(Double.init), date: date)
            Self.update(&snr, value: link.signal.snr.map(Double.init), date: date)
            lastSeen = date
        }

        private static func update(_ observations: inout Observations?, value: Double?, date: Date) {
            guard let value, value.isFinite else { return }
            if observations == nil { observations = Observations(value, date: date) }
            else { observations?.record(value, date: date) }
        }
    }

    private struct AccessPointID: Codable, Hashable, Sendable {
        let network: NetworkID
        let bssid: String
    }

    private var networks: [NetworkID: Profile] = [:]
    private var accessPoints: [AccessPointID: Profile] = [:]

    public init() {}

    public mutating func record(_ link: Link, at date: Date) {
        guard link.state == .connected, let network = link.network else { return }
        networks[network, default: Profile(date: date)].record(link, date: date)
        if let bssid = link.bssid, !bssid.isEmpty {
            accessPoints[AccessPointID(network: network, bssid: bssid.lowercased()), default: Profile(date: date)]
                .record(link, date: date)
        }
        if networks.count > 128, let oldest = networks.min(by: { $0.value.lastSeen < $1.value.lastSeen })?.key {
            networks.removeValue(forKey: oldest)
            accessPoints = accessPoints.filter { $0.key.network != oldest }
        }
        if accessPoints.count > 256,
           let oldest = accessPoints.min(by: { $0.value.lastSeen < $1.value.lastSeen })?.key {
            accessPoints.removeValue(forKey: oldest)
        }
    }

    public func profile(for network: NetworkID, bssid: String? = nil) -> Profile? {
        if let bssid { return accessPoints[AccessPointID(network: network, bssid: bssid.lowercased())] }
        return networks[network]
    }
}

public struct CandidatePerformance: Equatable, Sendable {
    public enum Potential: String, Equatable, Sendable {
        case limited = "Limited"
        case moderate = "Moderate"
        case strong = "Strong"
    }

    public let signalRSSI: PerformanceEvidence<Int>
    public let priorPHYRate: PerformanceEvidence<Double>
    public let wifiPotential: PerformanceEvidence<Potential>
    public let internetThroughput: PerformanceEvidence<Double> = .unknown

    public init(candidate: Candidate, profiles: PerformanceProfiles, at date: Date) {
        let signal = candidate.signal
        signalRSSI = signal.rssi.map(PerformanceEvidence.measured) ?? .unknown
        let phyHistory = Self.phyEvidence(candidate, profiles: profiles, date: date)
        priorPHYRate = phyHistory

        let bandScore: Double? = switch signal.band {
        case "2.4 GHz": 0.3
        case "5 GHz": 0.75
        case "6 GHz": 1
        default: nil
        }
        let widthScore = signal.channelWidthMHz.map { Self.clamp(Double($0 - 20) / 120) }
        let phyScore = candidate.supportedPHYs.max { $0.rawValue < $1.rawValue }.map { Double($0.rawValue) / 4 }
        var inputs = [(bandScore, 1.0), (widthScore, 1.0), (phyScore, 1.0)]

        var recentAPHistory = false
        if case .historical(let rate, let scope, let count, let observed) = phyHistory {
            let recency = 1 - date.timeIntervalSince(observed) / Self.historyLifetime
            let sampleWeight = min(1, Double(count) / 12)
            let scopeWeight = scope == .bssid ? 1.0 : 0.4
            inputs.append((Self.clamp(rate / 600), 2 * recency * sampleWeight * scopeWeight))
            recentAPHistory = scope == .bssid && recency >= 0.75 && count >= 6
        }

        let quality = signal.snr.map { Self.clamp(Double($0 - 10) / 30) }
            ?? signal.rssi.map { Self.clamp(Double($0 + 90) / 40) }
        let evidence = inputs.compactMap { value, weight in
            value.map { ($0, weight) }
        }
        guard let quality, !evidence.isEmpty else {
            wifiPotential = .unknown
            return
        }
        let score = (quality * 2 + evidence.reduce(0) { $0 + $1.0 * $1.1 })
            / (2 + evidence.reduce(0) { $0 + $1.1 })
        let potential: Potential
        switch min(score, quality + 0.25) {
        case 0.72...: potential = .strong
        case 0.4...: potential = .moderate
        default: potential = .limited
        }
        let confidence: PerformanceEvidence<Potential>.Confidence =
            signal.snr != nil && bandScore != nil && widthScore != nil && phyScore != nil && recentAPHistory
            ? .moderate : .low
        wifiPotential = .estimated(potential, confidence: confidence)
    }

    private static let historyLifetime: TimeInterval = 30 * 86_400

    private static func phyEvidence(_ candidate: Candidate, profiles: PerformanceProfiles, date: Date) -> PerformanceEvidence<Double> {
        let exact = candidate.bssid.flatMap { profiles.profile(for: candidate.network, bssid: $0)?.phyRate }
        if let exact, isUsable(exact, at: date) {
            return .historical(exact.typicalValue, scope: .bssid, samples: exact.count, lastObserved: exact.lastObserved)
        }
        if let broad = profiles.profile(for: candidate.network)?.phyRate, isUsable(broad, at: date) {
            return .historical(broad.typicalValue, scope: .ssid, samples: broad.count, lastObserved: broad.lastObserved)
        }
        return .unknown
    }

    private static func isUsable(_ history: PerformanceProfiles.Observations, at date: Date) -> Bool {
        history.count >= 3 && (0 ..< historyLifetime).contains(date.timeIntervalSince(history.lastObserved))
    }

    private static func clamp(_ value: Double) -> Double { max(0, min(1, value)) }
}
