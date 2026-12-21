import Foundation
import SwitchNETCore
import Testing

struct NetworkPreferenceTests {
    private let now = Date(timeIntervalSince1970: 1_760_000_000)
    private let current = NetworkID(ssid: Data("Current".utf8), security: 4)
    private let general = NetworkID(ssid: Data("General".utf8), security: 4)
    private let local = NetworkID(ssid: Data("Local".utf8), security: 4)

    private func link(_ network: NetworkID, rate: Double = 240) -> Link {
        Link(state: .connected, network: network, bssid: network.name,
             signal: Signal(rssi: -74, noise: -95), rate: rate)
    }

    private func snapshot(_ offset: Double, link: Link) -> NetworkSnapshot {
        NetworkSnapshot(link: link, identifiersAvailable: true, date: now.addingTimeInterval(offset))
    }

    private func scan(_ readings: [(NetworkID, Int)]) -> Scan {
        let nearby = readings.map { network, rssi in
            Candidate(network: network, bssid: network.name,
                      signal: Signal(rssi: rssi, noise: -95, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6])
        }
        return Scan(known: Set(readings.map(\.0)), nearby: nearby)
    }

    private func history(_ rates: [(NetworkID, Double)]) -> PerformanceProfiles {
        var profiles = PerformanceProfiles()
        for (network, rate) in rates {
            for _ in 0 ..< 12 {
                profiles.record(link(network, rate: rate), at: now)
            }
        }
        return profiles
    }

    @Test func localOnlyCandidateCannotReplaceAGeneralConnectionOrRecoverIt() {
        var engine = SwitchingEngine()
        var policy = SwitchingPolicy()
        policy.setPreference(NetworkPreference(purpose: .localOnly, priority: .preferred), for: local)
        let available = scan([(local, -45)])
        let profiles = history([(local, 900)])

        #expect(engine.evaluate(snapshot(0, link: link(current)), freshScan: available,
                                policy: policy, profiles: profiles) ==
            .stay("Nearby saved alternatives are marked Local only."))
        #expect(engine.evaluate(snapshot(10, link: Link(state: .disconnected)), freshScan: available,
                                policy: policy, profiles: profiles) ==
            .stay("Nearby saved alternatives are marked Local only."))
    }

    @Test func localOnlyUseSurvivesSleepAndRadioPowerChanges() {
        var engine = SwitchingEngine()
        var policy = SwitchingPolicy()
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: current)
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: local)
        let available = scan([(local, -55), (general, -43)])
        _ = engine.evaluate(snapshot(0, link: link(current)), policy: policy)
        engine.suspend()
        _ = engine.evaluate(snapshot(10, link: Link(state: .disabled)), policy: policy)

        #expect(engine.evaluate(snapshot(20, link: Link(state: .disconnected)), freshScan: available, policy: policy) ==
            .evaluating(local, 1))
        #expect(engine.evaluate(snapshot(30, link: Link(state: .disconnected)), freshScan: available, policy: policy) ==
            .recommend(local, improvement: nil))
    }

    @Test func manualNetworkChangeUpdatesRecoveryUse() {
        var engine = SwitchingEngine()
        var policy = SwitchingPolicy()
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: local)
        _ = engine.evaluate(snapshot(0, link: link(local)), policy: policy)
        _ = engine.evaluate(snapshot(5, link: Link(state: .disconnected)), policy: policy)
        _ = engine.evaluate(snapshot(10, link: link(current)), policy: policy)
        let available = scan([(local, -45), (general, -55)])

        #expect(engine.evaluate(snapshot(15, link: Link(state: .disconnected)), freshScan: available, policy: policy) ==
            .evaluating(general, 1))
    }

    @Test func priorityFavorsComparableCandidatesWithoutOverrulingLargeDifferences() {
        var policy = SwitchingPolicy()
        policy.setPreference(NetworkPreference(priority: .preferred), for: general)
        let available = scan([(general, -55), (local, -50)])

        var comparable = SwitchingEngine()
        #expect(comparable.evaluate(snapshot(0, link: link(current)), freshScan: available, policy: policy,
                                    profiles: history([(general, 800), (local, 800)])) ==
            .evaluating(general, 1))

        var largeDifference = SwitchingEngine()
        #expect(largeDifference.evaluate(snapshot(0, link: link(current)), freshScan: available, policy: policy,
                                         profiles: history([(general, 500), (local, 1200)])) ==
            .evaluating(local, 1))
    }

    @Test func priorityCannotBypassPerformanceEvidenceOrExclusions() {
        var engine = SwitchingEngine()
        var policy = SwitchingPolicy()
        policy.setPreference(NetworkPreference(priority: .preferred), for: general)
        let available = scan([(general, -45)])
        let expected = Decision.stay("No eligible saved network has enough evidence of better performance.")
        // A fast current link leaves no throughput advantage for priority to amplify.
        let fast = link(current, rate: 1100)
        #expect(engine.evaluate(snapshot(0, link: fast), freshScan: available, policy: policy) == expected)

        policy.excluded.insert(general)
        #expect(engine.evaluate(snapshot(10, link: fast), freshScan: available, policy: policy,
                                profiles: history([(general, 900)])) == expected)
    }

    @Test func preferencesRoundTripAndLegacySettingsUseDefaults() throws {
        let legacy = Data("""
          {"sampleInterval":5,"scanInterval":30,"minimumImprovement":10,"weakThreshold":-67,
           "stability":10,"switchCooldown":60,"failureCooldown":120,"excluded":[]}
          """.utf8)
        var policy = try JSONDecoder().decode(SwitchingPolicy.self, from: legacy)
        #expect(policy.preference(for: local) == NetworkPreference())
        let preference = NetworkPreference(purpose: .localOnly, priority: .preferred)
        policy.setPreference(preference, for: local)
        policy.excluded.insert(general)
        let decoded = try JSONDecoder().decode(SwitchingPolicy.self, from: JSONEncoder().encode(policy))
        #expect(decoded.preference(for: local) == preference)
        #expect(decoded.excluded.contains(general))
        policy.setPreference(NetworkPreference(), for: local)
        #expect(policy.preference(for: local) == NetworkPreference())
    }
}
