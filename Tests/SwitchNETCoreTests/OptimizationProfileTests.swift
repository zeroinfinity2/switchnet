import Foundation
import SwitchNETCore
import Testing

struct OptimizationProfileTests {
    private let date = Date(timeIntervalSince1970: 1_760_000_000)
    private let current = NetworkID(ssid: Data("Current".utf8), security: 4)
    private let faster = NetworkID(ssid: Data("Faster".utf8), security: 4)
    private let steadier = NetworkID(ssid: Data("Steadier".utf8), security: 4)

    private func snapshot(_ time: Double, rssi: Int = -74, rate: Double = 350) -> NetworkSnapshot {
        let link = Link(state: .connected, network: current, bssid: current.name,
                        signal: Signal(rssi: rssi, noise: -95), rate: rate)
        return NetworkSnapshot(link: link, identifiersAvailable: true, date: date.addingTimeInterval(time))
    }

    private var candidates: Scan {
        let nearby = [faster, steadier].map {
            Candidate(network: $0, bssid: $0.name,
                      signal: Signal(rssi: -55, noise: -95, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6])
        }
        return Scan(known: [faster, steadier], nearby: nearby)
    }

    private var observations: PerformanceProfiles {
        var profiles = PerformanceProfiles()
        for tick in 0 ..< 14 {
            let now = date.addingTimeInterval(Double(tick - 14) * 5)
            let jitter = tick.isMultiple(of: 2) ? 0 : 10
            for (network, rate, latency, rssi) in [
                (current, 350.0, 80, -67 - jitter),
                (faster, 900.0, 70, -56 - jitter),
                (steadier, 440.0, 16, -56)
            ] {
                let link = Link(state: .connected, network: network, bssid: network.name,
                                signal: Signal(rssi: rssi, noise: -95), rate: rate)
                profiles.record(link, at: now)
                if tick.isMultiple(of: 3) {
                    let check = ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: latency, tcpPort: 443)
                    profiles.recordGateway(check, on: link, at: now)
                }
            }
        }
        return profiles
    }

    @Test func selectedProfileChangesCandidateRankingAtEqualRSSI() {
        let profiles = observations
        let scenarios: [(OptimizationProfile, NetworkID, RecommendationBasis)] = [
            (.bandwidth, faster, .phyRate),
            (.latency, steadier, .gatewayLatency),
            (.reliability, steadier, .signalStability),
            (.balanced, steadier, .gatewayLatency)
        ]
        for (mode, network, basis) in scenarios {
            var policy = SwitchingPolicy()
            policy.optimizationProfile = mode
            var engine = SwitchingEngine()
            #expect(engine.evaluate(snapshot(0), freshScan: candidates, policy: policy, profiles: profiles) ==
                .evaluating(network, 1))
            #expect(engine.evaluate(snapshot(10), freshScan: candidates, policy: policy, profiles: profiles) ==
                .recommend(network, improvement: 19, basis: basis))
        }
    }

    @Test func scanEstimateQualifiesOnlyAWeakLinkWithALargeGain() {
        // Weak link at 350 Mbps; a Wi-Fi 6 80 MHz candidate at -55 dBm is estimated near 1 Gbps.
        var weak = SwitchingEngine()
        _ = weak.evaluate(snapshot(0), freshScan: candidates, policy: SwitchingPolicy())
        guard case .recommend(_, _, .estimatedRate) = weak.evaluate(snapshot(10), freshScan: candidates,
                                                                     policy: SwitchingPolicy()) else {
            Issue.record("Expected a recommendation from the scan estimate")
            return
        }
        // A healthy link never switches on an estimate alone.
        var healthy = SwitchingEngine()
        for time in [0.0, 10, 20] {
            #expect(healthy.evaluate(snapshot(time, rssi: -60, rate: 300), freshScan: candidates,
                                     policy: SwitchingPolicy()) ==
                .stay("Current connection has a healthy signal. No verified performance advantage."))
        }
        // Without band information there is no estimate, and signal strength alone does not qualify.
        let bare = Scan(known: [faster], nearby: [Candidate(network: faster, bssid: faster.name,
                                                            signal: Signal(rssi: -50, noise: -95))])
        var unknown = SwitchingEngine()
        #expect(unknown.evaluate(snapshot(0), freshScan: bare, policy: SwitchingPolicy()) ==
            .stay("No eligible saved network has enough evidence of better performance."))
    }

    @Test func everyProfileRecoversAVeryWeakLinkWithoutHistory() {
        let scan = { (rssi: Int) in
            Scan(known: [faster], nearby: [Candidate(network: faster, bssid: faster.name,
                                                     signal: Signal(rssi: rssi, noise: -95, band: "5 GHz", channelWidthMHz: 80),
                                                     supportedPHYs: [.wifi6])])
        }
        func decide(_ profile: OptimizationProfile, current: Int, candidate: Int, rate: Double = 0) -> Decision {
            var policy = SwitchingPolicy()
            policy.optimizationProfile = profile
            var engine = SwitchingEngine()
            _ = engine.evaluate(snapshot(0, rssi: current, rate: rate), freshScan: scan(candidate), policy: policy)
            return engine.evaluate(snapshot(10, rssi: current, rate: rate), freshScan: scan(candidate), policy: policy)
        }
        for profile in [OptimizationProfile.latency, .reliability] {
            #expect(decide(profile, current: -85, candidate: -55, rate: 12) ==
                .recommend(faster, improvement: 30, basis: .recovery))
        }
        for profile in OptimizationProfile.allCases {
            #expect(decide(profile, current: -85, candidate: -55) == .recommend(faster, improvement: 30, basis: .recovery))
            // A weak link that still runs fast is not failing.
            #expect(decide(profile, current: -85, candidate: -55, rate: 900) ==
                .stay("No eligible saved network has enough evidence of better performance."))
            // Under the 20 dB margin, or on a healthy link, recovery does not apply.
            #expect(decide(profile, current: -74, candidate: -55) ==
                .stay("No eligible saved network has enough evidence of better performance."))
            #expect(decide(profile, current: -66, candidate: -40) ==
                .stay("Current connection has a healthy signal. No verified performance advantage."))
        }
    }

    @Test func healthyLinkRequiresALargerPerformanceAdvantage() {
        var engine = SwitchingEngine()
        let profiles = observations
        let policy = SwitchingPolicy()
        _ = engine.evaluate(snapshot(0, rssi: -56, rate: 850), freshScan: candidates, policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(10, rssi: -56, rate: 850), freshScan: candidates,
                                policy: policy, profiles: profiles) ==
            .stay("Current connection has a healthy signal. No verified performance advantage."))
    }

    @Test func latencyNeedsComparableGatewayPortsAndIgnoresHTTPFailures() {
        var profiles = PerformanceProfiles()
        let gateway = ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 10, tcpPort: 80)
        let otherPort = ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 80, tcpPort: 443)
        let endpoint = ConnectivityCheck(target: .httpsEndpoint, outcome: .httpStatus(503), milliseconds: 700)
        let otherLink = Link(state: .connected, network: faster, bssid: faster.name, rate: 1200)
        for _ in 0 ..< 12 {
            profiles.record(otherLink, at: date)
            profiles.recordGateway(gateway, on: otherLink, at: date)
            profiles.recordGateway(otherPort, on: snapshot(0).link, at: date)
            profiles.recordGateway(endpoint, on: snapshot(0).link, at: date)
        }

        var policy = SwitchingPolicy()
        policy.optimizationProfile = .latency
        var engine = SwitchingEngine()
        #expect(engine.evaluate(snapshot(0), freshScan: candidates, policy: policy, profiles: profiles) ==
            .stay("No eligible saved network has enough evidence of better performance."))
        #expect(profiles.profile(for: current)?.gatewayLatencies?.count == 1)
    }

    @Test func changingProfileRestartsStabilityAndCanReadOlderSettings() throws {
        var policy = try JSONDecoder().decode(SwitchingPolicy.self, from: Data("""
          {"sampleInterval":5,"scanInterval":30,"minimumImprovement":10,"weakThreshold":-67,
           "stability":10,"switchCooldown":60,"failureCooldown":120,"excluded":[]}
          """.utf8))
        #expect(policy.optimizationProfile == .balanced)
        var engine = SwitchingEngine()
        let profiles = observations
        _ = engine.evaluate(snapshot(0), freshScan: candidates, policy: policy, profiles: profiles)
        policy.optimizationProfile = .latency
        #expect(engine.evaluate(snapshot(10), freshScan: candidates, policy: policy, profiles: profiles) ==
            .evaluating(steadier, 1))
        let encoded = try JSONEncoder().encode(policy)
        #expect(try JSONDecoder().decode(SwitchingPolicy.self, from: encoded).optimizationProfile == .latency)
    }
}
