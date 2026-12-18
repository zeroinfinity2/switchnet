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
        case .bandwidth: .phyRate
        case .latency: .gatewayLatency
        case .reliability: .signalStability
        }
    }
}

public enum RecommendationBasis: String, Codable, Sendable {
    case phyRate, gatewayLatency, signalStability, recovery

    func explanation(for network: NetworkID) -> String {
        switch self {
        case .phyRate: "Prior PHY rates favor a faster Wi-Fi link on \(network.name)."
        case .gatewayLatency: "Prior checks suggest faster TCP handshakes to the gateway on \(network.name)."
        case .signalStability: "Prior samples suggest more stable Wi-Fi signal quality on \(network.name)."
        case .recovery: "\(network.name) is a stable recovery option."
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

        if let currentRate, currentRate > 0, let prior = reading(estimate.priorPHYRate, date: date) {
            let gain = (prior.value - currentRate) / max(prior.value, currentRate)
            scores.append(Contribution(basis: .phyRate, advantage: gain * prior.confidence * weights.phyRate))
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

        if let required = policy.optimizationProfile.requiredBasis,
           !scores.contains(where: { $0.basis == required && $0.advantage > 0 }) {
            return nil
        }

        // Use a higher switching penalty to preserve an already healthy link.
        let penalty = currentRSSI >= policy.weakThreshold ? 0.28 : 0.15
        let performanceGain = scores.reduce(0) { $0 + $1.advantage }
        guard performanceGain > penalty,
              let basis = scores.max(by: { $0.advantage < $1.advantage })?.basis else { return nil }

        // Advertised capability estimates help order qualified candidates, and cannot qualify a switch on their own.
        let potentialWeight: Double
        switch estimate.wifiPotential {
        case .estimated(.strong, .moderate): potentialWeight = 0.04
        case .estimated(.strong, .low): potentialWeight = 0.02
        case .estimated(.limited, _): potentialWeight = -0.04
        default: potentialWeight = 0
        }
        let score = performanceGain + potentialWeight - penalty
        return score > 0 ? Self(score: score, basis: basis) : nil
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
