import Foundation
import SwitchNETCore
import Testing

struct SwitchingEngineTests {
    private let current = NetworkID(ssid: Data("Current".utf8), security: 4)
    private let alternative = NetworkID(ssid: Data("Alternative".utf8), security: 4)
    private let origin = Date(timeIntervalSinceReferenceDate: 1000)
    private var policy = SwitchingPolicy()

    private var profiles: PerformanceProfiles {
        var profiles = PerformanceProfiles()
        for ap in ["ap-1", "ap-2"] {
            let link = Link(state: .connected, network: alternative, bssid: ap, rate: 800)
            for _ in 0 ..< 12 { profiles.record(link, at: origin) }
        }
        return profiles
    }

    private func snapshot(_ time: Double, rssi: Int = -75, state: RadioState = .connected,
                          network: NetworkID? = nil, authorized: Bool = true, rate: Double = 240) -> NetworkSnapshot {
        let link = Link(state: state, network: state == .connected ? network ?? current : nil,
                        signal: Signal(rssi: state == .connected ? rssi : nil),
                        rate: state == .connected ? rate : nil)
        return NetworkSnapshot(link: link, identifiersAvailable: authorized, date: origin.addingTimeInterval(time))
    }

    private func scan(_ rssi: Int = -55, known: Bool = true, bssid: String? = "ap-1") -> Scan {
        Scan(known: known ? [alternative] : [], nearby: [
            Candidate(network: alternative, bssid: bssid, signal: Signal(rssi: rssi, noise: -94, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6])
        ])
    }

    @Test func strongerCandidateNeedsTwoFreshObservationsAcrossTenSeconds() {
        var engine = SwitchingEngine()
        #expect(engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
        #expect(engine.evaluate(snapshot(10), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
        #expect(engine.evaluate(snapshot(10), freshScan: scan(), policy: policy, profiles: profiles) ==
            .recommend(alternative, improvement: 20, basis: .phyRate))
    }

    @Test func marginalImprovementCannotQualify() {
        var engine = SwitchingEngine()
        for time in [0.0, 10, 20] {
            #expect(engine.evaluate(snapshot(time), freshScan: scan(-69), policy: policy, profiles: profiles) ==
                .stay("No eligible saved network has enough evidence of better performance."))
        }
    }

    @Test func fluctuatingCandidateRestartsItsObservationWindow() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        _ = engine.evaluate(snapshot(5), freshScan: scan(-74), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(10), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
    }

    @Test func healthyCurrentLinkStaysConnected() {
        var engine = SwitchingEngine()
        #expect(engine.evaluate(snapshot(0, rssi: -55, rate: 1_000), freshScan: scan(-40), policy: policy, profiles: profiles) ==
            .stay("Current connection has a healthy signal. No verified performance advantage."))
    }

    @Test func currentSignalIsSmoothed() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0, rssi: -55, rate: 1_000), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(5, rssi: -75, rate: 1_000), freshScan: scan(-40), policy: policy, profiles: profiles) ==
            .stay("Current connection has a healthy signal. No verified performance advantage."))
    }

    @Test func duplicateTimestampAndChangingAccessPointsCannotEstablishStability() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
        #expect(engine.evaluate(snapshot(10), freshScan: scan(bssid: "ap-2"), policy: policy, profiles: profiles) ==
            .evaluating(alternative, 1))
    }

    @Test func staleObservationsReset() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        // Older than the slowest scan cadence (twice the scan interval plus slack).
        let stale = policy.scanInterval * 2 + policy.sampleInterval + 6
        #expect(engine.evaluate(snapshot(stale), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
    }

    @Test func observationsSurviveTheStrongLinkScanInterval() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        // Samples between scans keep the first sighting.
        #expect(engine.evaluate(snapshot(25), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
        guard case .recommend = engine.evaluate(snapshot(35), freshScan: scan(), policy: policy, profiles: profiles) else {
            Issue.record("Expected the second sighting to complete the stability check")
            return
        }
    }

    @Test func lostConnectionBypassesSwitchCooldown() {
        var engine = SwitchingEngine()
        engine.lastSuccessfulSwitch = origin
        #expect(engine.evaluate(snapshot(5), freshScan: scan(), policy: policy, profiles: profiles) ==
            .stay("Switching cooldown active."))
        _ = engine.evaluate(snapshot(10, state: .disconnected), freshScan: scan(), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(20, state: .disconnected), freshScan: scan(), policy: policy, profiles: profiles) ==
            .recommend(alternative, improvement: nil))
    }

    @Test func failedCandidateRemainsInCooldown() {
        var engine = SwitchingEngine()
        engine.lastFailure[alternative] = origin
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(10), freshScan: scan(), policy: policy, profiles: profiles) ==
            .stay("No eligible saved network has enough evidence of better performance."))
        _ = engine.evaluate(snapshot(120), freshScan: scan(), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(130), freshScan: scan(), policy: policy, profiles: profiles) ==
            .recommend(alternative, improvement: 20, basis: .phyRate))
    }

    @Test func exclusionAndUnknownProfilesSuppressRecommendations() {
        var engine = SwitchingEngine()
        var policy = policy
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        policy.excluded.insert(alternative)
        #expect(engine.evaluate(snapshot(10), freshScan: scan(), policy: policy, profiles: profiles) ==
            .stay("No eligible saved network has enough evidence of better performance."))
        policy.excluded.removeAll()
        #expect(engine.evaluate(snapshot(20), freshScan: scan(known: false), policy: policy, profiles: profiles) ==
            .stay("No eligible saved network has enough evidence of better performance."))
    }

    @Test func manualChangeAllowsNewConnectionToSettle() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        let other = NetworkID(ssid: Data("Manual".utf8), security: 4)
        #expect(engine.evaluate(snapshot(10, network: other), freshScan: scan(), policy: policy, profiles: profiles) ==
            .stay("The connection changed. Allowing it time to settle."))
    }

    @Test func wifiOffAndPermissionLossClearEvidence() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        #expect(engine.evaluate(snapshot(5, state: .disabled), policy: policy, profiles: profiles) == .waiting("Wi-Fi is off."))
        #expect(engine.evaluate(snapshot(10), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
        #expect(engine.evaluate(snapshot(15, authorized: false), policy: policy, profiles: profiles) ==
            .waiting("Waiting for macOS to provide Wi-Fi identifiers."))
        #expect(engine.evaluate(snapshot(20), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
    }

    @Test func redactedBssidCannotConfirmStability() {
        var engine = SwitchingEngine()
        #expect(engine.evaluate(snapshot(0), freshScan: scan(bssid: nil), policy: policy, profiles: profiles) ==
            .waiting("Access point identifiers are unavailable for stability checks."))
    }

    @Test func sleepInvalidationRequiresFreshEvidenceAfterWake() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan(), policy: policy, profiles: profiles)
        engine.invalidateScan()
        #expect(engine.evaluate(snapshot(10), freshScan: scan(), policy: policy, profiles: profiles) == .evaluating(alternative, 1))
    }

    @Test func mockProviderIsDeterministicAndReadOnly() async throws {
        let mock: any WiFiProvider = MockWiFiProvider(scenario: .fluctuating)
        #expect(await mock.sample().network?.name == "Home_5G")
        #expect(try await mock.scan().nearby.first?.signal.rssi == -56)
        #expect(try await mock.scan().nearby.first?.signal.rssi == -72)
    }
}
