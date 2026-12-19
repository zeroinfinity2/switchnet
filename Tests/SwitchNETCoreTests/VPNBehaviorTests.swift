import Foundation
import SwitchNETCore
import Testing

struct VPNBehaviorTests {
    private let now = Date(timeIntervalSince1970: 1_760_000_000)
    private let network = NetworkID(ssid: Data("Saved".utf8), security: 4)

    private var scan: Scan {
        Scan(known: [network], nearby: [
            Candidate(network: network, bssid: "ap-1",
                      signal: Signal(rssi: -55, noise: -95, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6])
        ])
    }

    private func snapshot(_ seconds: Double) -> NetworkSnapshot {
        NetworkSnapshot(link: Link(state: .disconnected), identifiersAvailable: true,
                        date: now.addingTimeInterval(seconds))
    }

    @Test func tunnelObservationsRemainUncertainAndInspectionFailuresRemainUnknown() {
        #expect(VPNStatus.resolve(activeService: true, tunnelObserved: false, inspectionComplete: false) == .active)
        #expect(VPNStatus.resolve(activeService: false, tunnelObserved: true, inspectionComplete: true) == .possible)
        #expect(VPNStatus.resolve(activeService: false, tunnelObserved: false, inspectionComplete: false) == .unknown)
        #expect(VPNStatus.resolve(activeService: false, tunnelObserved: false, inspectionComplete: true) == .notDetected)
    }

    @Test func defaultPolicyHoldsRecommendationsEvenDuringRecovery() {
        for status in [VPNStatus.active, .possible, .unknown] {
            var engine = SwitchingEngine()
            let result = engine.evaluate(snapshot(0), freshScan: scan, policy: SwitchingPolicy(), vpnStatus: status)
            #expect(result == .waiting("\(status.label). Recommendations paused by VPN settings."))
        }
    }

    @Test func continueIsExplicitAndVPNChangesRestartStability() {
        var engine = SwitchingEngine()
        var policy = SwitchingPolicy()
        policy.vpnBehavior = .continueRecommendations
        #expect(engine.evaluate(snapshot(0), freshScan: scan, policy: policy, vpnStatus: .active) == .evaluating(network, 1))
        #expect(engine.evaluate(snapshot(10), freshScan: scan, policy: policy, vpnStatus: .active) ==
            .recommend(network, improvement: nil))
        #expect(engine.evaluate(snapshot(15), freshScan: scan, policy: policy, vpnStatus: .possible) == .evaluating(network, 1))
    }

    @Test func pausedEvidenceCannotBeReusedAfterVPNEnds() {
        var engine = SwitchingEngine()
        let policy = SwitchingPolicy()
        _ = engine.evaluate(snapshot(0), freshScan: scan, policy: policy, vpnStatus: .notDetected)
        _ = engine.evaluate(snapshot(5), freshScan: scan, policy: policy, vpnStatus: .active)
        #expect(engine.evaluate(snapshot(10), freshScan: scan, policy: policy, vpnStatus: .notDetected) == .evaluating(network, 1))
    }

    @Test func olderPreferencesUsePauseAndSelectionPersists() throws {
        let data = Data("""
        {"sampleInterval":5,"scanInterval":30,"minimumImprovement":10,"weakThreshold":-67,
        "stability":10,"switchCooldown":60,"failureCooldown":120,"excluded":[]}
        """.utf8)
        var policy = try JSONDecoder().decode(SwitchingPolicy.self, from: data)
        #expect(policy.vpnBehavior == .pauseRecommendations)
        policy.vpnBehavior = .continueRecommendations
        let reopened = try JSONDecoder().decode(SwitchingPolicy.self, from: JSONEncoder().encode(policy))
        #expect(reopened.vpnBehavior == .continueRecommendations)
    }
}
