import Foundation

public struct SwitchingPolicy: Codable, Equatable, Sendable {
    public var sampleInterval: Double = 5
    public var scanInterval: Double = 30
    public var minimumImprovement: Double = 10
    public var weakThreshold: Double = -67
    public var stability: Double = 10
    public var switchCooldown: Double = 60
    public var failureCooldown: Double = 120
    public var excluded: Set<NetworkID> = []

    public init() {}

    public var verificationInterval: Double { min(scanInterval, 10) }
}

public enum Decision: Equatable, Sendable {
    case waiting(String)
    case stay(String)
    case evaluating(NetworkID, Int)
    case recommend(NetworkID, improvement: Int?)

    public var explanation: String {
        switch self {
        case .waiting(let reason), .stay(let reason): reason
        case .evaluating(let network, let count):
            "Checking signal stability for \(network.name) (\(count) \(count == 1 ? "observation" : "observations"))."
        case .recommend(let network, let improvement):
            improvement.map { "\(network.name) is consistently \($0) dB stronger." }
                ?? "\(network.name) is a stable recovery option."
        }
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
    private var currentID: NetworkID?
    private var currentBSSID: String?
    private var wasConnected = false
    private var lastChange: Date?
    private var candidates: [Candidate] = []
    private var lastScan: Date?

    public var lastSuccessfulSwitch: Date?
    public var lastFailure: [NetworkID: Date] = [:]

    public init() {}

    public mutating func invalidateScan() {
        observations.removeAll()
        candidates.removeAll()
        lastScan = nil
    }

    public mutating func evaluate(
        _ snapshot: NetworkSnapshot, freshScan: Scan? = nil, policy: SwitchingPolicy
    ) -> Decision {
        let link = snapshot.link
        let now = snapshot.date
        guard link.state == .connected || link.state == .disconnected else {
            self = Self()
            return .waiting(link.state == .disabled ? "Wi-Fi is off." : "Wi-Fi interface unavailable.")
        }
        guard snapshot.identifiersAvailable, link.state != .connected || link.network != nil else {
            invalidateScan()
            currentRSSI = nil
            return .waiting("Waiting for macOS to provide Wi-Fi identifiers.")
        }

        let connected = link.state == .connected
        if !connected && wasConnected { invalidateScan() }
        if connected && (link.network != currentID || link.bssid != currentBSSID) {
            if wasConnected, link.network != currentID { lastChange = now }
            if currentID != nil || lastScan != nil { invalidateScan() }
            currentRSSI = nil
        }
        currentID = link.network
        currentBSSID = link.bssid
        wasConnected = connected
        currentRSSI = link.signal.rssi.map { smooth(currentRSSI, Double($0)) }

        // Allow a full fast-scan interval plus sampling and CoreWLAN completion slack.
        let freshness = policy.verificationInterval + policy.sampleInterval + 5
        if let lastScan, now.timeIntervalSince(lastScan) > freshness { invalidateScan() }

        if connected {
            guard let currentRSSI else { return .waiting("Waiting for current signal data.") }
            if currentRSSI >= policy.weakThreshold {
                invalidateScan()
                return .stay("Current connection has a healthy signal.")
            }
            if let lastChange, now.timeIntervalSince(lastChange) < policy.switchCooldown {
                invalidateScan()
                return .stay("The connection changed. Allowing it time to settle.")
            }
            if let lastSuccessfulSwitch, now.timeIntervalSince(lastSuccessfulSwitch) < policy.switchCooldown {
                invalidateScan()
                return .stay("Switching cooldown active.")
            }
        }

        if let freshScan {
            lastScan = now
            candidates = freshScan.nearby.filter {
                freshScan.known.contains($0.network) && $0.network != currentID
                    && $0.network.ssid != currentID?.ssid
            }
            var updated: [String: Observation] = [:]
            for candidate in candidates {
                guard let bssid = candidate.bssid, let rssi = candidate.signal.rssi,
                      signalQualifies(Double(rssi), policy: policy) else { continue }
                let key = observationKey(candidate, bssid)
                guard updated[key] == nil else { continue }
                if var prior = observations[key], now > prior.last {
                    prior.last = now
                    prior.count += 1
                    prior.rssi = smooth(prior.rssi, Double(rssi))
                    updated[key] = prior
                } else {
                    updated[key] = observations[key] ?? Observation(first: now, last: now, count: 1, rssi: Double(rssi))
                }
            }
            observations = updated
        }

        let ranked = candidates.compactMap { candidate -> (Candidate, Observation)? in
            guard !policy.excluded.contains(candidate.network),
                  lastFailure[candidate.network].map({ now.timeIntervalSince($0) >= policy.failureCooldown }) ?? true,
                  let bssid = candidate.bssid, let record = observations[observationKey(candidate, bssid)],
                  signalQualifies(record.rssi, policy: policy) else { return nil }
            return (candidate, record)
        }.sorted { left, right in
            let leftScore = left.1.rssi + qualityAdjustment(left.0.signal)
            let rightScore = right.1.rssi + qualityAdjustment(right.0.signal)
            if leftScore == rightScore { return left.0.network.name < right.0.network.name }
            return leftScore > rightScore
        }

        guard let (candidate, record) = ranked.first else {
            if candidates.contains(where: { $0.bssid == nil }) {
                return .waiting("Access point identifiers are unavailable for stability checks.")
            }
            return .stay("No eligible saved network has a sufficient signal advantage.")
        }
        guard record.count >= 2, record.last.timeIntervalSince(record.first) >= policy.stability else {
            return .evaluating(candidate.network, record.count)
        }
        return .recommend(candidate.network, improvement: currentRSSI.map { Int((record.rssi - $0).rounded()) })
    }

    private func signalQualifies(_ rssi: Double, policy: SwitchingPolicy) -> Bool {
        if let currentRSSI { return rssi - currentRSSI >= policy.minimumImprovement }
        return rssi >= policy.weakThreshold
    }

    private func observationKey(_ candidate: Candidate, _ bssid: String) -> String {
        "\(candidate.network.ssid.base64EncodedString())/\(candidate.network.security)/\(bssid)"
    }

    private func smooth(_ previous: Double?, _ sample: Double) -> Double {
        previous.map { 0.65 * $0 + 0.35 * sample } ?? sample
    }

    private func qualityAdjustment(_ signal: Signal) -> Double {
        guard let snr = signal.snr else { return 0 }
        return Double(max(-3, min(3, (snr - 20) / 4)))
    }
}
