import Foundation
import SwitchNETCore
import Testing

/// Replays the December 20 case: the Mac stayed on an extender's 5 GHz network after moving next to
/// the main router. The extender's 2.4 GHz network had fast link rates on record from near the extender.
@Suite struct RecommendationReplayTests {
    private let start = Date(timeIntervalSince1970: 1_766_000_000)
    private let extender5 = NetworkID(ssid: Data("Ext 5G".utf8), security: 13)
    private let extender24 = NetworkID(ssid: Data("Ext 2.4G".utf8), security: 3)
    private let router5 = NetworkID(ssid: Data("Router 5G".utf8), security: 13)
    private let router24 = NetworkID(ssid: Data("Router 2.4G".utf8), security: 13)

    private func snapshot(_ time: Double) -> NetworkSnapshot {
        let link = Link(state: .connected, network: extender5, bssid: "e5", signal: Signal(rssi: -80, noise: -92),
                        rate: 50)
        return NetworkSnapshot(link: link, identifiersAvailable: true, date: start.addingTimeInterval(time))
    }

    private var scan: Scan {
        let nearby = [
            Candidate(network: extender24, bssid: "e24",
                      signal: Signal(rssi: -58, noise: -92, band: "2.4 GHz", channelWidthMHz: 20), supportedPHYs: [.wifi4]),
            Candidate(network: router5, bssid: "r5",
                      signal: Signal(rssi: -44, noise: -92, band: "5 GHz", channelWidthMHz: 80), supportedPHYs: [.wifi6]),
            Candidate(network: router24, bssid: "r24",
                      signal: Signal(rssi: -28, noise: -92, band: "2.4 GHz", channelWidthMHz: 20), supportedPHYs: [.wifi6])
        ]
        return Scan(known: [extender5, extender24, router5, router24], nearby: nearby)
    }

    /// An hour of history for the extender's 2.4 GHz network recorded at -34 dBm and 186 Mbps.
    private var history: PerformanceProfiles {
        var profiles = PerformanceProfiles()
        for tick in 0 ..< 60 {
            let link = Link(state: .connected, network: extender24, bssid: "e24",
                            signal: Signal(rssi: -34, noise: -92), rate: 186)
            profiles.record(link, at: start.addingTimeInterval(Double(tick - 720) * 5))
        }
        return profiles
    }

    @Test func recommendsTheRouters5GHzNetworkNotTheDistantExtender() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: scan, policy: SwitchingPolicy(), profiles: history)
        let decision = engine.evaluate(snapshot(10), freshScan: scan, policy: SwitchingPolicy(), profiles: history)
        guard case .recommend(let network, _, let basis) = decision else {
            Issue.record("Expected a recommendation, got \(decision)")
            return
        }
        #expect(network == router5)
        #expect(basis == .estimatedRate)
    }

    @Test func historyStillAppliesWhereItWasRecorded() {
        // Back near the extender, its 2.4 GHz signal matches the history again.
        var nearExtender = scan
        nearExtender = Scan(known: nearExtender.known, nearby: [
            Candidate(network: extender24, bssid: "e24",
                      signal: Signal(rssi: -35, noise: -92, band: "2.4 GHz", channelWidthMHz: 20), supportedPHYs: [.wifi4])
        ])
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0), freshScan: nearExtender, policy: SwitchingPolicy(), profiles: history)
        #expect(engine.evaluate(snapshot(10), freshScan: nearExtender, policy: SwitchingPolicy(), profiles: history) ==
            .recommend(extender24, improvement: 45, basis: .phyRate))
    }
}
