import Foundation

public enum OptimizationProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case balanced = "Balanced"
    case bandwidth = "Bandwidth"
    case latency = "Latency"
    case reliability = "Reliability"

    public var id: Self { self }

    fileprivate var weights: (phyRate: Double, latency: Double, stability: Double) {
        switch self {
        case .balanced: (0.5, 0.3, 0.2)
        case .bandwidth: (0.85, 0.1, 0.05)
        case .latency: (0.1, 0.85, 0.05)
        case .reliability: (0.1, 0.05, 0.85)
        }
    }

    fileprivate var requiredBasis: RecommendationBasis? {
        switch self {
        case .balanced: nil
        case .bandwidth: .phyRate   // or .estimatedRate; see `satisfies`
        case .latency: .gatewayLatency
        case .reliability: .signalStability
        }
    }
}

public enum RecommendationBasis: String, Codable, Sendable {
    case phyRate, gatewayLatency, signalStability, recovery, estimatedRate, leaveHotspot

    /// Throughput evidence from the current scan stands in for prior PHY rates.
    fileprivate func satisfies(_ required: RecommendationBasis) -> Bool {
        self == required || (required == .phyRate && self == .estimatedRate)
    }

    func explanation(for network: NetworkID) -> String {
        switch self {
        case .phyRate: "Prior PHY rates favor a faster Wi-Fi link on \(network.name)."
        case .gatewayLatency: "Prior checks suggest faster TCP handshakes to the gateway on \(network.name)."
        case .signalStability: "Prior samples suggest more stable Wi-Fi signal quality on \(network.name)."
        case .recovery: "\(network.name) is a stable recovery option."
        case .estimatedRate: "The current scan suggests a much faster Wi-Fi link on \(network.name)."
        case .leaveHotspot: "\(network.name) is available. Switching saves the hotspot's cellular data."
        }
    }
}

struct PerformanceComparison {
    let score: Double
    let basis: RecommendationBasis

    private struct Contribution {
        let basis: RecommendationBasis
        let advantage: Double
    }

    static func assess(_ candidate: Candidate, current: Link, currentRate: Double?, currentRSSI: Double?,
                       profiles: PerformanceProfiles, policy: SwitchingPolicy, date: Date) -> Self? {
        let estimate = CandidatePerformance(candidate: candidate, profiles: profiles, at: date)
        guard current.state == .connected else {
            guard case .estimated(let potential, _) = estimate.wifiPotential else { return nil }
            let potentialRank = switch potential {
            case .strong: 3.0
            case .moderate: 2.0
            case .limited: 1.0
            }
            return Self(score: potentialRank, basis: .recovery)
        }
        guard let network = current.network, let currentRSSI else { return nil }
        let weights = policy.optimizationProfile.weights
        var scores: [Contribution] = []

        // Throughput: prior PHY rates count in proportion to how well the candidate's signal now matches
        // the signal they were recorded at; the current scan's estimate fills the rest.
        if let currentRate, currentRate > 0 {
            let live = LinkRateEstimate.rate(for: candidate).map { rate in
                (rate - currentRate) / max(rate, currentRate) * liveConfidence * weights.phyRate
            }
            if let prior = reading(estimate.priorPHYRate, date: date) {
                let gain = (prior.value - currentRate) / max(prior.value, currentRate)
                let place = locationMatch(candidate, profiles: profiles, date: date)
                let history = gain * prior.confidence * weights.phyRate
                let advantage = place * history + (1 - place) * (live ?? 0)
                scores.append(Contribution(basis: place >= 0.5 || live == nil ? .phyRate : .estimatedRate, advantage: advantage))
            } else if let live {
                scores.append(Contribution(basis: .estimatedRate, advantage: live))
            }
        }

        if let latency = bestGatewayComparison(candidate, currentNetwork: network, currentBSSID: current.bssid,
                                               profiles: profiles, date: date) {
            scores.append(Contribution(basis: .gatewayLatency, advantage: latency * weights.latency))
        }

        if let stability = lowerIsBetter(candidate, currentNetwork: network, currentBSSID: current.bssid,
                                         profiles: profiles, date: date, minimumSamples: 6,
                                         minimumDifferenceScale: 2, metric: { $0.snrVariation }) {
            scores.append(Contribution(basis: .signalStability, advantage: stability.gain * stability.confidence * weights.stability))
        }

        let performanceGain = scores.reduce(0) { $0 + $1.advantage }
        let recovery = performanceGain >= 0 && recovers(candidate, estimate: estimate, currentRate: currentRate,
                                                         currentRSSI: currentRSSI, policy: policy)
            ? Self(score: recoveryScore, basis: .recovery) : nil

        if let required = policy.optimizationProfile.requiredBasis,
           !scores.contains(where: { $0.basis.satisfies(required) && $0.advantage > 0 }) {
            return recovery
        }

        // Use a higher switching penalty to preserve an already healthy link.
        let penalty = currentRSSI >= policy.weakThreshold ? 0.28 : 0.15
        guard performanceGain > penalty,
              let basis = scores.max(by: { $0.advantage < $1.advantage })?.basis else { return recovery }

        // Advertised capability estimates help order qualified candidates, and cannot qualify a switch on their own.
        let potentialWeight: Double
        switch estimate.wifiPotential {
        case .estimated(.strong, .moderate): potentialWeight = 0.04
        case .estimated(.strong, .low): potentialWeight = 0.02
        case .estimated(.limited, _): potentialWeight = -0.04
        default: potentialWeight = 0
        }
        let score = performanceGain + potentialWeight - penalty
        return score > 0 ? Self(score: score, basis: basis) : recovery
    }

    /// Ranks recovery below any candidate with a verified advantage.
    private static let recoveryScore = 0.001
    /// How much stronger than a weak link a candidate must be to recover without a verified advantage, in dB.
    static let recoveryMargin = 20.0

    /// Whether a candidate can rescue a weak link in any profile, even with no history to compare.
    /// A weak link that still runs fast is not failing, so a known live rate must be at most half the candidate's estimate.
    private static func recovers(_ candidate: Candidate, estimate: CandidatePerformance, currentRate: Double?,
                                 currentRSSI: Double, policy: SwitchingPolicy) -> Bool {
        guard currentRSSI < policy.weakThreshold, let rssi = candidate.signal.rssi.map(Double.init),
              rssi >= policy.weakThreshold, rssi - currentRSSI >= recoveryMargin,
              case .estimated(let potential, _) = estimate.wifiPotential else { return false }
        if let currentRate, currentRate > 0 {
            guard let rate = LinkRateEstimate.rate(for: candidate), rate >= currentRate * 2 else { return false }
        }
        return potential != .limited
    }

    /// How much the current scan's evidence is trusted against history: an estimate, not a measurement.
    static let liveConfidence = 0.5

    /// Prior link rates describe where they were recorded. When the candidate is now much weaker
    /// than its typical recorded signal, the Mac has probably moved and that history no longer applies.
    /// Full weight within 6 dB, none at 18 dB or more.
    static func locationMatch(_ candidate: Candidate, profiles: PerformanceProfiles, date: Date) -> Double {
        guard let now = candidate.signal.rssi,
              case .historical(let typical, _, _, _) = profiles.evidence(
                for: candidate.network, bssid: candidate.bssid, at: date, metric: { $0.rssi })
        else { return 1 }
        let weaker = typical - Double(now)
        return max(0, min(1, 1 - (weaker - 6) / 12))
    }

    private static func bestGatewayComparison(_ candidate: Candidate, currentNetwork: NetworkID, currentBSSID: String?,
                                              profiles: PerformanceProfiles, date: Date) -> Double? {
        // Compare the same service port and prefer the best-supported comparison before looking at its result.
        let readings = [UInt16(443), UInt16(80)].compactMap { port in
            lowerIsBetter(candidate, currentNetwork: currentNetwork, currentBSSID: currentBSSID, profiles: profiles,
                          date: date, minimumSamples: 2, minimumDifferenceScale: 10, confidenceSamples: 4) {
                $0.gatewayLatencies?[port]
            }
        }
        guard let best = readings.max(by: { $0.confidence < $1.confidence }) else { return nil }
        return best.gain * best.confidence
    }

    private static func lowerIsBetter(
        _ candidate: Candidate, currentNetwork: NetworkID, currentBSSID: String?, profiles: PerformanceProfiles,
        date: Date, minimumSamples: Int, minimumDifferenceScale: Double, confidenceSamples: Double = 12,
        metric: (PerformanceProfiles.Profile) -> PerformanceProfiles.Observations?
    ) -> (gain: Double, confidence: Double)? {
        let current = profiles.evidence(for: currentNetwork, bssid: currentBSSID, at: date,
                                        minimumSamples: minimumSamples, metric: metric)
        let alternative = profiles.evidence(for: candidate.network, bssid: candidate.bssid, at: date,
                                            minimumSamples: minimumSamples, metric: metric)
        guard let current = reading(current, date: date, confidenceSamples: confidenceSamples),
              let alternative = reading(alternative, date: date, confidenceSamples: confidenceSamples) else { return nil }
        let gain = (current.value - alternative.value) / max(current.value, alternative.value, minimumDifferenceScale)
        return (gain, min(current.confidence, alternative.confidence))
    }

    private static func reading(_ evidence: PerformanceEvidence<Double>, date: Date,
                                confidenceSamples: Double = 12) -> (value: Double, confidence: Double)? {
        guard case .historical(let value, let scope, let samples, let observed) = evidence else { return nil }
        let scopeWeight = scope == .bssid ? 1.0 : 0.4
        let freshness = 1 - date.timeIntervalSince(observed) / PerformanceProfiles.historyLifetime
        return (value, scopeWeight * freshness * min(1, Double(samples) / confidenceSamples))
    }
}
