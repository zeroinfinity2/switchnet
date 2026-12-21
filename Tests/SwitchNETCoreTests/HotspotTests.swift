import Foundation
import Testing
@testable import SwitchNETCore

@Suite struct HotspotTests {
    private let start = Date(timeIntervalSince1970: 1_766_000_000)
    private let phone = NetworkID(ssid: Data("Phone".utf8), security: 4)
    private let home = NetworkID(ssid: Data("Home 5G".utf8), security: 13)

    /// Vendor elements captured from an iPhone Personal Hotspot beacon, plus a WPA element.
    private let iPhoneElements = Data([0xDD, 0x08, 0x00, 0x17, 0xF2, 0x06, 0x01, 0x01, 0x03, 0x03,
                                       0xDD, 0x06, 0x00, 0x50, 0xF2, 0x02, 0x01, 0x01])
    private let routerElements = Data([0x00, 0x04, 0x48, 0x6F, 0x6D, 0x65,
                                       0xDD, 0x07, 0x8C, 0xFD, 0xF0, 0x01, 0x01, 0x02, 0x01,
                                       0xDD, 0x06, 0x00, 0x17, 0xF2, 0x01, 0x00, 0x00])

    @Test func recognizesTheHotspotElement() {
        #expect(Hotspot.advertised(in: iPhoneElements))
        #expect(!Hotspot.advertised(in: routerElements))
        #expect(!Hotspot.advertised(in: nil))
        #expect(!Hotspot.advertised(in: Data([0xDD, 0x09, 0x00, 0x17])))
    }

    private func snapshot(_ time: Double, on network: NetworkID, rssi: Int, hotspot: Bool) -> NetworkSnapshot {
        let link = Link(state: .connected, network: network, bssid: "current",
                        signal: Signal(rssi: rssi, noise: -92, band: "5 GHz"), rate: 400)
        return NetworkSnapshot(link: link, identifiersAvailable: true, date: start.addingTimeInterval(time), onHotspot: hotspot)
    }

    private func scan(_ candidate: NetworkID, rssi: Int, hotspot: Bool = false) -> Scan {
        Scan(known: [phone, home], nearby: [
            Candidate(network: candidate, bssid: "ap", signal: Signal(rssi: rssi, noise: -92, band: "5 GHz"), isHotspot: hotspot)
        ])
    }

    @Test func recommendsLeavingAStrongHotspotForUsableWiFi() {
        var engine = SwitchingEngine()
        _ = engine.evaluate(snapshot(0, on: phone, rssi: -38, hotspot: true), freshScan: scan(home, rssi: -62), policy: SwitchingPolicy())
        let decision = engine.evaluate(snapshot(10, on: phone, rssi: -38, hotspot: true), freshScan: scan(home, rssi: -62),
                                       policy: SwitchingPolicy())
        guard case .recommend(home, _, .leaveHotspot) = decision else {
            Issue.record("Expected to leave the hotspot, got \(decision)")
            return
        }
    }

    @Test func staysOnTheHotspotWhenWiFiIsWeak() {
        var engine = SwitchingEngine()
        for time in [0.0, 10, 20] {
            #expect(engine.evaluate(snapshot(time, on: phone, rssi: -38, hotspot: true), freshScan: scan(home, rssi: -75),
                                    policy: SwitchingPolicy()) ==
                .stay("Connected to a personal hotspot. No saved Wi-Fi network nearby has a usable signal."))
        }
    }

    @Test func neverRecommendsAHotspotOverAHealthyLink() {
        var engine = SwitchingEngine()
        for time in [0.0, 10, 20] {
            let decision = engine.evaluate(snapshot(time, on: home, rssi: -60, hotspot: false),
                                           freshScan: scan(phone, rssi: -35, hotspot: true), policy: SwitchingPolicy())
            if case .recommend = decision { Issue.record("Recommended a hotspot over a healthy link") }
            if case .evaluating = decision { Issue.record("Evaluated a hotspot over a healthy link") }
        }
    }

    @Test func automaticNeverJoinsAHotspotButLeavesOneInBothModes() {
        let toPhone = Decision.recommend(phone, improvement: 30, basis: .recovery)
        let toHome = Decision.recommend(home, improvement: nil, basis: .leaveHotspot)
        func check(_ mode: SwitchingMode, _ decision: Decision, rssi: Int) -> Result<NetworkID, AutomaticSwitching.Hold> {
            AutomaticSwitching.check(mode: mode, decision: decision, currentRSSI: rssi, policy: SwitchingPolicy(),
                                     pausedUntil: nil, attempts: [], hotspots: [phone], now: start, eligibility: { _ in nil })
        }
        #expect(check(.automatic, toPhone, rssi: -80) == .failure(.hotspot))
        #expect(check(.stayConnected, toPhone, rssi: -80) == .failure(.hotspot))
        #expect(check(.automatic, toHome, rssi: -38) == .success(home))
        #expect(check(.stayConnected, toHome, rssi: -38) == .success(home))
    }

    @Test func offersARecommendedHotspotUntilDeclined() {
        let toPhone = Decision.recommend(phone, improvement: nil, basis: .recovery)
        #expect(HotspotOffer.candidate(for: toPhone, hotspots: [phone], declined: [:], now: start) == phone)
        #expect(HotspotOffer.candidate(for: toPhone, hotspots: [], declined: [:], now: start) == nil)
        #expect(HotspotOffer.candidate(for: .stay("x"), hotspots: [phone], declined: [:], now: start) == nil)
        #expect(HotspotOffer.candidate(for: toPhone, hotspots: [phone], declined: [phone: start.addingTimeInterval(-600)], now: start) == nil)
        #expect(HotspotOffer.candidate(for: toPhone, hotspots: [phone], declined: [phone: start.addingTimeInterval(-1801)], now: start) == phone)
    }

    @Test func recommendsAHotspotWhenDisconnectedWithNothingElse() {
        var engine = SwitchingEngine()
        let disconnected = { (time: Double) in
            NetworkSnapshot(link: Link(state: .disconnected), identifiersAvailable: true, date: self.start.addingTimeInterval(time))
        }
        let phoneOnly = Scan(known: [phone, home], nearby: [
            Candidate(network: phone, bssid: "p", signal: Signal(rssi: -40, noise: -92, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6], isHotspot: true)
        ])
        _ = engine.evaluate(disconnected(0), freshScan: phoneOnly, policy: SwitchingPolicy())
        guard case .recommend(phone, _, _) = engine.evaluate(disconnected(10), freshScan: phoneOnly, policy: SwitchingPolicy()) else {
            Issue.record("Expected the hotspot to be recommended with no other network")
            return
        }
    }

    @Test func prefersRegularWiFiOverAHotspotWhenDisconnected() {
        var engine = SwitchingEngine()
        let disconnected = { (time: Double) in
            NetworkSnapshot(link: Link(state: .disconnected), identifiersAvailable: true, date: self.start.addingTimeInterval(time))
        }
        let both = Scan(known: [phone, home], nearby: [
            Candidate(network: phone, bssid: "p", signal: Signal(rssi: -40, noise: -92, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6], isHotspot: true),
            Candidate(network: home, bssid: "h", signal: Signal(rssi: -60, noise: -92, band: "5 GHz", channelWidthMHz: 80),
                      supportedPHYs: [.wifi6])
        ])
        _ = engine.evaluate(disconnected(0), freshScan: both, policy: SwitchingPolicy())
        guard case .recommend(home, _, _) = engine.evaluate(disconnected(10), freshScan: both, policy: SwitchingPolicy()) else {
            Issue.record("Expected regular Wi-Fi over the hotspot")
            return
        }
    }
}
