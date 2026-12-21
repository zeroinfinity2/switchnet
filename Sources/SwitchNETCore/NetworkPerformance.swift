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

        /// Combines two histories of the same metric, weighting each typical value by its sample count.
        fileprivate func merged(with other: Observations) -> Observations {
            var result = self
            let total = count + other.count
            result.typicalValue = (typicalValue * Double(count) + other.typicalValue * Double(other.count)) / Double(total)
            result.count = total
            result.lastObserved = max(lastObserved, other.lastObserved)
            return result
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
        public private(set) var snrVariation: Observations?
        public private(set) var gatewayLatencies: [UInt16: Observations]?
        public private(set) var lastSeen: Date

        fileprivate init(date: Date) { lastSeen = date }

        fileprivate mutating func record(_ link: Link, date: Date) {
            Self.update(&phyRate, value: link.rate.flatMap { $0 > 0 ? $0 : nil }, date: date)
            Self.update(&rssi, value: link.signal.rssi.map(Double.init), date: date)
            let signalToNoise = link.signal.snr.map(Double.init)
            if let signalToNoise, let snr, (0 ... 60).contains(date.timeIntervalSince(snr.lastObserved)) {
                Self.update(&snrVariation, value: abs(signalToNoise - snr.typicalValue), date: date)
            }
            Self.update(&snr, value: signalToNoise, date: date)
            lastSeen = date
        }

        fileprivate mutating func recordGateway(milliseconds: Int, port: UInt16, date: Date) {
            var latency = gatewayLatencies?[port]
            Self.update(&latency, value: Double(milliseconds), date: date)
            if gatewayLatencies == nil { gatewayLatencies = [:] }
            gatewayLatencies?[port] = latency
            lastSeen = date
        }

        fileprivate func merged(with other: Profile) -> Profile {
            func combine(_ a: Observations?, _ b: Observations?) -> Observations? {
                switch (a, b) {
                case let (a?, b?): a.merged(with: b)
                default: a ?? b
                }
            }
            var result = self
            result.phyRate = combine(phyRate, other.phyRate)
            result.rssi = combine(rssi, other.rssi)
            result.snr = combine(snr, other.snr)
            result.snrVariation = combine(snrVariation, other.snrVariation)
            var latencies = gatewayLatencies ?? [:]
            for (port, value) in other.gatewayLatencies ?? [:] { latencies[port] = combine(latencies[port], value) }
            result.gatewayLatencies = latencies.isEmpty ? nil : latencies
            result.lastSeen = max(lastSeen, other.lastSeen)
            return result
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
        updateProfiles(network: network, bssid: link.bssid, at: date) { $0.record(link, date: date) }
    }

    public mutating func recordGateway(_ check: ConnectivityCheck, on link: Link, at date: Date) {
        guard link.state == .connected, let network = link.network,
              check.target == .gateway, check.outcome == .connected,
              let port = check.tcpPort, port == 80 || port == 443,
              let duration = check.milliseconds, duration >= 0 else { return }
        updateProfiles(network: network, bssid: link.bssid, at: date) {
            $0.recordGateway(milliseconds: duration, port: port, date: date)
        }
    }

    private mutating func updateProfiles(network: NetworkID, bssid: String?, at date: Date,
                                         update: (inout Profile) -> Void) {
        update(&networks[network, default: Profile(date: date)])
        if let bssid, !bssid.isEmpty {
            update(&accessPoints[AccessPointID(network: network, bssid: bssid.lowercased()), default: Profile(date: date)])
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

    /// Moves history recorded under a connection's negotiated security (for example WPA2 Personal)
    /// to its saved profile (for example WPA2/WPA3 Personal). Earlier versions identified the current
    /// connection by negotiated security, so one network's history could be split in two.
    /// Returns true when anything moved.
    @discardableResult
    public mutating func adoptSavedProfiles(_ saved: Set<NetworkID>) -> Bool {
        func target(_ id: NetworkID) -> NetworkID? {
            guard !saved.contains(id),
                  let profile = NetworkID.savedProfile(ssid: id.ssid, negotiatedSecurity: id.security, among: saved),
                  profile != id else { return nil }
            return profile
        }
        var moved = false
        for (id, profile) in networks {
            guard let destination = target(id) else { continue }
            networks[id] = nil
            networks[destination] = networks[destination].map { $0.merged(with: profile) } ?? profile
            moved = true
        }
        for (key, profile) in accessPoints {
            guard let destination = target(key.network) else { continue }
            let newKey = AccessPointID(network: destination, bssid: key.bssid)
            accessPoints[key] = nil
            accessPoints[newKey] = accessPoints[newKey].map { $0.merged(with: profile) } ?? profile
            moved = true
        }
        return moved
    }

    public func profile(for network: NetworkID, bssid: String? = nil) -> Profile? {
        if let bssid { return accessPoints[AccessPointID(network: network, bssid: bssid.lowercased())] }
        return networks[network]
    }

    static let historyLifetime: TimeInterval = 30 * 86_400

    func evidence(for network: NetworkID, bssid: String?, at date: Date, minimumSamples: Int = 3,
                  metric: (Profile) -> Observations?) -> PerformanceEvidence<Double> {
        if let bssid, let exact = profile(for: network, bssid: bssid).flatMap(metric),
           Self.isUsable(exact, at: date, minimumSamples: minimumSamples) {
            return .historical(exact.typicalValue, scope: .bssid, samples: exact.count, lastObserved: exact.lastObserved)
        }
        if let broad = profile(for: network).flatMap(metric),
           Self.isUsable(broad, at: date, minimumSamples: minimumSamples) {
            return .historical(broad.typicalValue, scope: .ssid, samples: broad.count, lastObserved: broad.lastObserved)
        }
        return .unknown
    }

    private static func isUsable(_ history: Observations, at date: Date, minimumSamples: Int) -> Bool {
        history.count >= minimumSamples && (0 ..< historyLifetime).contains(date.timeIntervalSince(history.lastObserved))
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
        let phyHistory = profiles.evidence(for: candidate.network, bssid: candidate.bssid, at: date) { $0.phyRate }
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
            let recency = 1 - date.timeIntervalSince(observed) / PerformanceProfiles.historyLifetime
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

    private static func clamp(_ value: Double) -> Double { max(0, min(1, value)) }
}
