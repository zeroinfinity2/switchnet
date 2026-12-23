import Foundation

public struct NetworkPreference: Codable, Equatable, Sendable {
    public enum Purpose: String, Codable, CaseIterable, Identifiable, Sendable {
        case general = "General use"
        case localOnly = "Local only"

        public var id: Self { self }
    }

    public enum Priority: String, Codable, CaseIterable, Identifiable, Sendable {
        case low = "Low"
        case normal = "Normal"
        case preferred = "Preferred"

        public var id: Self { self }

        fileprivate var rankingAdjustment: Double {
            switch self {
            case .low: -0.035
            case .normal: 0
            case .preferred: 0.035
            }
        }
    }

    public var purpose: Purpose
    public var priority: Priority

    public init(purpose: Purpose = .general, priority: Priority = .normal) {
        self.purpose = purpose
        self.priority = priority
    }
}

public struct SwitchingPolicy: Codable, Equatable, Sendable {
    public var sampleInterval: Double = 5
    public var scanInterval: Double = 30
    public var minimumImprovement: Double = 10
    public var weakThreshold: Double = -67
    public var stability: Double = 10
    public var switchCooldown: Double = 60
    public var failureCooldown: Double = 120
    public var excluded: Set<NetworkID> = []
    private var selectedProfile: OptimizationProfile?
    private var selectedVPNBehavior: VPNBehavior?
    private var networkPreferences: [NetworkID: NetworkPreference]?

    public var optimizationProfile: OptimizationProfile {
        get { selectedProfile ?? .balanced }
        set { selectedProfile = newValue }
    }

    public var vpnBehavior: VPNBehavior {
        get { selectedVPNBehavior ?? .pauseRecommendations }
        set { selectedVPNBehavior = newValue }
    }

    public init() {}

    public func preference(for network: NetworkID) -> NetworkPreference {
        networkPreferences?[network] ?? NetworkPreference()
    }

    public mutating func setPreference(_ preference: NetworkPreference, for network: NetworkID) {
        var preferences = networkPreferences ?? [:]
        preferences[network] = preference == NetworkPreference() ? nil : preference
        networkPreferences = preferences.isEmpty ? nil : preferences
    }

    public var verificationInterval: Double { min(scanInterval, 10) }
}

public enum Decision: Equatable, Sendable {
    case waiting(String)
    case stay(String)
    case evaluating(NetworkID, Int)
    case recommend(NetworkID, improvement: Int?, basis: RecommendationBasis = .recovery)

    public var explanation: String {
        switch self {
        case .waiting(let reason), .stay(let reason): reason
        case .evaluating(let network, _):
            "Checking whether \(network.name) is a better choice…"
        case .recommend(let network, _, let basis): basis.explanation(for: network)
        }
    }

    /// The same recommendation with a different signal margin. History keeps the first event only,
    /// since the margin varies between scans.
    public func continuesRecommendation(_ previous: Decision) -> Bool {
        guard case .recommend(let network, _, let basis) = self,
              case .recommend(let previousNetwork, _, let previousBasis) = previous else { return false }
        return network == previousNetwork && basis == previousBasis
    }
}

public struct SwitchingEngine: Sendable {
    private struct Observation: Sendable {
        var first: Date
        var last: Date
        var count: Int
        var rssi: Double
    }

    private var observations: [String: Observation] = [:]
    private var currentRSSI: Double?
    private var currentPHYRate: Double?
    private var currentBand: String?
    private var onHotspot = false
    private var currentID: NetworkID?
    private var currentBSSID: String?
    private var lastConnectedNetwork: NetworkID?
    private var lastChange: Date?
    private var candidates: [Candidate] = []
    private var lastScan: Date?
    private var lastPolicy: SwitchingPolicy?
    private var lastVPNStatus: VPNStatus?

    public var lastSuccessfulSwitch: Date?
    public var lastFailure: [NetworkID: Date] = [:]
    /// See `SwitchingMemory.avoidedUntil`.
    public var avoidedUntil: [NetworkID: Date] = [:]

    public init() {}

    public mutating func invalidateScan() {
        observations.removeAll()
        candidates.removeAll()
        lastScan = nil
    }

    public mutating func suspend() {
        invalidateScan()
        currentID = nil
        currentBSSID = nil
        currentRSSI = nil
        currentPHYRate = nil
        currentBand = nil
    }

    public mutating func evaluate(
        _ snapshot: NetworkSnapshot, freshScan: Scan? = nil, policy: SwitchingPolicy,
        profiles: PerformanceProfiles = PerformanceProfiles(), vpnStatus: VPNStatus = .notDetected
    ) -> Decision {
        let link = snapshot.link
        let now = snapshot.date
        if let lastPolicy, lastPolicy != policy { invalidateScan() }
        lastPolicy = policy
        if lastVPNStatus != vpnStatus { invalidateScan() }
        lastVPNStatus = vpnStatus
        guard policy.vpnBehavior.allowsRecommendations(status: vpnStatus) else {
            suspend()
            return .waiting(vpnStatus.pauseExplanation)
        }
        guard link.state == .connected || link.state == .disconnected else {
            suspend()
            return .waiting(link.state == .disabled ? "Wi-Fi is off." : "Wi-Fi isn’t available right now.")
        }
        guard snapshot.identifiersAvailable, link.state != .connected || link.network != nil else {
            suspend()
            return .waiting("SwitchNET can’t see network names yet.")
        }

        let connected = link.state == .connected
        if !connected && currentID != nil { suspend() }
        if connected && (link.network != currentID || link.bssid != currentBSSID) {
            if let lastConnectedNetwork, link.network != lastConnectedNetwork { lastChange = now }
            if currentID != nil || lastScan != nil { invalidateScan() }
            currentRSSI = nil
            currentPHYRate = nil
        }
        if connected {
            currentID = link.network
            currentBSSID = link.bssid
            lastConnectedNetwork = link.network
            currentRSSI = link.signal.rssi.map { smooth(currentRSSI, Double($0)) }
            currentPHYRate = link.rate.flatMap { $0.isFinite && $0 > 0 ? smooth(currentPHYRate, $0) : nil }
            currentBand = link.signal.band
            onHotspot = snapshot.onHotspot
        }

        // Scans come as rarely as twice the scan interval on a strong link; allow that plus
        // sampling and CoreWLAN completion slack, so results survive until the next scan.
        let freshness = policy.scanInterval * 2 + policy.sampleInterval + 5
        if let lastScan, !(0 ... freshness).contains(now.timeIntervalSince(lastScan)) { invalidateScan() }

        if connected {
            guard currentRSSI != nil else { return .waiting("Checking your signal…") }
            if let lastChange, now.timeIntervalSince(lastChange) < policy.switchCooldown {
                invalidateScan()
                return .stay("Your network changed. Giving the connection a minute to settle.")
            }
            if let lastSuccessfulSwitch, now.timeIntervalSince(lastSuccessfulSwitch) < policy.switchCooldown {
                invalidateScan()
                return .stay("You just switched. Giving the connection a minute to settle.")
            }
        }

        if let freshScan {
            lastScan = now
            candidates = freshScan.nearby.filter {
                freshScan.known.contains($0.network) && $0.network != currentID
                    && $0.network.ssid != currentID?.ssid
            }
        }

        let purpose = lastConnectedNetwork.map { policy.preference(for: $0).purpose } ?? .general
        let included = candidates.filter {
            !policy.excluded.contains($0.network) && avoidedUntil[$0.network].map { now >= $0 } ?? true
        }
        let samePurpose = included.filter { policy.preference(for: $0.network).purpose == purpose }
        var qualified: [String: Observation] = [:]
        let currentHotspot = connected && onHotspot
        let ranked = samePurpose.compactMap { candidate -> (candidate: Candidate, record: Observation,
                                                           comparison: PerformanceComparison, rank: Double)? in
            // Leaving a hotspot for regular Wi-Fi needs only a usable signal. A hotspot is only a way out of a weak link.
            let leavesHotspot = currentHotspot && !candidate.isHotspot
            if candidate.isHotspot, !currentHotspot, let currentRSSI, currentRSSI >= policy.weakThreshold { return nil }
            guard lastFailure[candidate.network].map({ now.timeIntervalSince($0) >= policy.failureCooldown }) ?? true,
                  let bssid = candidate.bssid, let rssi = candidate.signal.rssi,
                  leavesHotspot ? Double(rssi) >= policy.weakThreshold
                                : signalQualifies(Double(rssi), band: candidate.signal.band, policy: policy),
                  let comparison = leavesHotspot
                      ? PerformanceComparison(score: 1 + Double(rssi) / 1000, basis: .leaveHotspot)
                      : PerformanceComparison.assess(candidate, current: link, currentRate: currentPHYRate,
                                                     currentRSSI: currentRSSI, profiles: profiles,
                                                     policy: policy, date: now)
            else { return nil }
            let key = observationKey(candidate, bssid)
            guard qualified[key] == nil else { return nil }

            var record: Observation
            if let prior = observations[key] {
                record = prior
                if freshScan != nil, now > prior.last {
                    record.last = now
                    record.count += 1
                    record.rssi = smooth(prior.rssi, Double(rssi))
                }
            } else if freshScan != nil {
                record = Observation(first: now, last: now, count: 1, rssi: Double(rssi))
            } else {
                return nil
            }
            guard leavesHotspot ? record.rssi >= policy.weakThreshold
                                : signalQualifies(record.rssi, band: candidate.signal.band, policy: policy) else { return nil }
            qualified[key] = record
            let priority = policy.preference(for: candidate.network).priority
            let hotspotPenalty = candidate.isHotspot && !currentHotspot ? 10.0 : 0
            return (candidate, record, comparison, comparison.score + priority.rankingAdjustment - hotspotPenalty)
        }.sorted { left, right in
            if left.rank != right.rank { return left.rank > right.rank }
            if left.record.rssi != right.record.rssi { return left.record.rssi > right.record.rssi }
            return left.candidate.network.name < right.candidate.network.name
        }
        observations = qualified

        guard let (candidate, record, comparison, _) = ranked.first else {
            if !included.isEmpty, samePurpose.isEmpty {
                return .stay(purpose == .localOnly
                    ? "No other Local only network is nearby."
                    : "The saved networks nearby are marked Local only.")
            }
            if samePurpose.contains(where: { $0.bssid == nil }) {
                return .waiting("Waiting for details about nearby networks.")
            }
            if currentHotspot {
                return .stay("You’re on a personal hotspot. No saved Wi-Fi network nearby is strong enough.")
            }
            if let currentRSSI, currentRSSI >= policy.weakThreshold {
                return .stay("You’re on a good connection. Nothing nearby is clearly better.")
            }
            if currentRSSI != nil {
                return .stay("Your signal is weak, but no saved network nearby is clearly better.")
            }
            return .stay("No saved network nearby is strong enough to recommend.")
        }
        guard record.count >= 2, record.last.timeIntervalSince(record.first) >= policy.stability else {
            return .evaluating(candidate.network, record.count)
        }
        return .recommend(candidate.network, improvement: currentRSSI.map { Int((record.rssi - $0).rounded()) },
                          basis: comparison.basis)
    }

    private func signalQualifies(_ rssi: Double, band: String?, policy: SwitchingPolicy) -> Bool {
        guard let currentRSSI else { return rssi >= policy.weakThreshold }
        if currentRSSI < policy.weakThreshold {
            return rssi >= policy.weakThreshold || rssi - currentRSSI >= policy.minimumImprovement
        }
        // Higher bands reach less far, so the same router's 5 or 6 GHz network reads well below its 2.4 GHz one.
        let allowance = policy.minimumImprovement + (currentBand != nil && Self.bandRank(band) > Self.bandRank(currentBand) ? Self.higherBandAllowance : 0)
        return rssi >= policy.weakThreshold && rssi >= currentRSSI - allowance
    }

    /// Extra signal a higher-band candidate may lack against a healthy current link, in dB.
    static let higherBandAllowance = 15.0

    private static func bandRank(_ band: String?) -> Int {
        switch band {
        case "2.4 GHz": 1
        case "5 GHz": 2
        case "6 GHz": 3
        default: 0
        }
    }

    private func observationKey(_ candidate: Candidate, _ bssid: String) -> String {
        "\(candidate.network.ssid.base64EncodedString())/\(candidate.network.security)/\(bssid.lowercased())"
    }

    private func smooth(_ previous: Double?, _ sample: Double) -> Double {
        previous.map { 0.65 * $0 + 0.35 * sample } ?? sample
    }
}
