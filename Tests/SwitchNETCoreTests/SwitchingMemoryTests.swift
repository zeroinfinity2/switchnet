import Foundation
import Testing
@testable import SwitchNETCore

@Suite struct SwitchingMemoryTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private let cafe = NetworkID(ssid: Data("Cafe".utf8), security: 4)
    private let hotel = NetworkID(ssid: Data("Hotel".utf8), security: 4)
    private let phone = NetworkID(ssid: Data("Phone".utf8), security: 13)

    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    /// On the cafe's network, then switched automatically to the hotel's.
    private func afterAutomaticSwitch() -> SwitchingMemory {
        var memory = SwitchingMemory()
        _ = memory.connected(to: cafe, at: at(0))
        #expect(memory.switchFinished(to: hotel, from: cafe, accepted: true, automatic: true, at: at(1)) == nil)
        #expect(memory.connected(to: hotel, at: at(1)) == nil)
        return memory
    }

    @Test func itsOwnSwitchIsNotTheUsersChoice() {
        let memory = afterAutomaticSwitch()
        #expect(memory.userChoiceAt == nil)
        #expect(memory.attempts == [at(1)])
        #expect(memory.avoidedUntil.isEmpty)
    }

    @Test func aFailedSwitchThatRestoresTheNetworkIsNotTheUsersChoice() {
        var memory = SwitchingMemory()
        _ = memory.connected(to: cafe, at: at(0))
        #expect(memory.switchFinished(to: hotel, from: cafe, accepted: false, automatic: true, at: at(1)) == nil)
        _ = memory.connected(to: cafe, at: at(1))
        #expect(memory.userChoiceAt == nil)
        #expect(memory.attempts.count == 1)
    }

    @Test func reconnectingToTheSameNetworkIsNotAChange() {
        var memory = SwitchingMemory()
        _ = memory.connected(to: cafe, at: at(0))
        _ = memory.connected(to: cafe, at: at(5))
        #expect(memory.userChoiceAt == nil)
    }

    @Test func leavingSoonAfterAnAutomaticSwitchAvoidsThatNetworkForADay() {
        var memory = afterAutomaticSwitch()
        #expect(memory.connected(to: cafe, at: at(3)) == hotel)
        #expect(memory.userChoiceAt == at(3))
        #expect(memory.avoidedUntil == [hotel: at(3 + 24 * 60)])
    }

    @Test func leavingWithASwitchButtonCountsToo() {
        var memory = afterAutomaticSwitch()
        #expect(memory.switchFinished(to: phone, from: hotel, accepted: true, automatic: false, at: at(4)) == hotel)
        #expect(memory.connected(to: phone, at: at(4)) == nil)
        #expect(memory.userChoiceAt == at(4))
    }

    @Test func leavingLaterOrChoosingItAgainKeepsTheNetwork() {
        var later = afterAutomaticSwitch()
        #expect(later.connected(to: cafe, at: at(20)) == nil)
        #expect(later.avoidedUntil.isEmpty)

        var again = afterAutomaticSwitch()
        _ = again.connected(to: cafe, at: at(3))
        _ = again.connected(to: hotel, at: at(8))
        #expect(again.avoidedUntil.isEmpty)
        // The user picked it this time, so leaving says nothing about SwitchNET's choice.
        #expect(again.connected(to: cafe, at: at(9)) == nil)
    }

    @Test func oldAttemptsAreForgotten() {
        var memory = SwitchingMemory()
        for minute in [0.0, 10, 45] { _ = memory.switchFinished(to: hotel, from: cafe, accepted: false, automatic: true, at: at(minute)) }
        #expect(memory.attempts == [at(45)])
    }

    @Test func anIgnoredHotspotQuestionIsNotRepeatedForHalfAnHour() {
        var memory = SwitchingMemory()
        let phoneAnswers = [0.0, 3, 29, 30].map { memory.shouldNotify(aboutHotspot: phone, at: at($0)) }
        #expect(phoneAnswers == [true, false, false, true])
        let otherHotspot = memory.shouldNotify(aboutHotspot: hotel, at: at(30))
        #expect(otherHotspot)
    }

    @Test func aDeclinedHotspotIsNotOffered() {
        var memory = SwitchingMemory()
        let decision = Decision.recommend(phone, improvement: nil, basis: .recovery)
        #expect(memory.hotspotOffer(for: decision, hotspots: [phone], now: at(0)) == phone)
        memory.declineHotspot(phone, at: at(0))
        #expect(memory.hotspotOffer(for: decision, hotspots: [phone], now: at(29)) == nil)
        #expect(memory.hotspotOffer(for: decision, hotspots: [phone], now: at(31)) == phone)
    }

    /// A weak network that works beside a strong one without internet. The user goes back by hand after a minute.
    /// Before networks were avoided, SwitchNET switched to the broken one six times an hour.
    @Test(arguments: [SwitchingMode.automatic, .stayConnected])
    func doesNotKeepReturningToANetworkTheUserLeft(mode: SwitchingMode) {
        var engine = SwitchingEngine(), memory = SwitchingMemory()
        let policy = SwitchingPolicy()
        var current = cafe, goesBack: Date?, switches = 0
        for step in 0 ..< 720 {
            let now = start.addingTimeInterval(Double(step) * 5)
            if let date = goesBack, now >= date { current = cafe; goesBack = nil }
            _ = memory.connected(to: current, at: now)
            engine.avoidedUntil = memory.avoidedUntil
            let onCafe = current == cafe
            let link = Link(state: .connected, network: current, bssid: onCafe ? "c" : "h",
                            signal: Signal(rssi: onCafe ? -72 : -45, noise: -92, band: onCafe ? "2.4 GHz" : "5 GHz"), rate: onCafe ? 60 : 900)
            let other = onCafe
                ? Candidate(network: hotel, bssid: "h", signal: Signal(rssi: -45, noise: -92, band: "5 GHz", channelWidthMHz: 80), supportedPHYs: [.wifi6])
                : Candidate(network: cafe, bssid: "c", signal: Signal(rssi: -72, noise: -92, band: "2.4 GHz", channelWidthMHz: 20), supportedPHYs: [.wifi4])
            let decision = engine.evaluate(NetworkSnapshot(link: link, identifiersAvailable: true, date: now),
                                           freshScan: step.isMultiple(of: 2) ? Scan(known: [cafe, hotel], nearby: [other]) : nil, policy: policy)
            guard onCafe, case .success(let candidate) = AutomaticSwitching.check(
                mode: mode, decision: decision, currentRSSI: -72, policy: policy, pausedUntil: nil, attempts: memory.attempts,
                userChoiceAt: memory.userChoiceAt, now: now, eligibility: { _ in nil }) else { continue }
            _ = memory.switchFinished(to: candidate, from: current, accepted: true, automatic: true, at: now)
            engine.lastSuccessfulSwitch = now
            current = candidate
            goesBack = now.addingTimeInterval(60)
            switches += 1
        }
        #expect(switches == 1)
    }
}

@Suite struct WiFiRestartGuardTests {
    @Test func quittingWaitsForARestartInProgress() async {
        let restart = WiFiRestartGuard()
        #expect(restart.begin())
        #expect(restart.prepareToQuit())
        Task.detached {
            try? await Task.sleep(for: .milliseconds(150))
            restart.end()
        }
        let started = ContinuousClock.now
        await restart.waitUntilFinished()
        #expect(ContinuousClock.now - started >= .milliseconds(100))
    }

    @Test func noRestartBeginsOnceQuitting() async {
        let restart = WiFiRestartGuard()
        #expect(!restart.prepareToQuit())
        #expect(!restart.begin())
        await restart.waitUntilFinished()
    }
}
