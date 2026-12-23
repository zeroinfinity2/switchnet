import Foundation
import Testing
@testable import SwitchNETCore

@Suite struct AutomaticSwitchingTests {
    private let now = Date(timeIntervalSince1970: 1_766_000_000)
    private let candidate = NetworkID(ssid: Data("Router 5G".utf8), security: 13)
    private var upgrade: Decision { .recommend(candidate, improvement: 40, basis: .phyRate) }

    private func check(_ mode: SwitchingMode, _ decision: Decision? = nil, rssi: Int? = -45, pausedUntil: Date? = nil,
                       attempts: [Date] = [], userChoiceAt: Date? = nil, ineligible: ManualSwitching.Ineligible? = nil) -> Result<NetworkID, AutomaticSwitching.Hold> {
        AutomaticSwitching.check(mode: mode, decision: decision ?? upgrade, currentRSSI: rssi, policy: SwitchingPolicy(),
                                 pausedUntil: pausedUntil, attempts: attempts, userChoiceAt: userChoiceAt, now: now, eligibility: { _ in ineligible })
    }

    @Test func monitorOnlyNeverSwitches() {
        #expect(check(.monitorOnly) == .failure(.monitorOnly))
    }

    @Test func automaticActsOnAnUpgradeOnAHealthyLink() {
        #expect(check(.automatic) == .success(candidate))
    }

    @Test func stayConnectedActsOnlyOnAWeakLink() {
        #expect(check(.stayConnected, rssi: -45) == .failure(.upgradeInStayConnected))
        #expect(check(.stayConnected, rssi: nil) == .failure(.upgradeInStayConnected))
        #expect(check(.stayConnected, rssi: -75) == .success(candidate))
    }

    @Test func pauseHoldsTimedAndIndefinitely() {
        #expect(check(.automatic, pausedUntil: now.addingTimeInterval(600)) == .failure(.paused(until: now.addingTimeInterval(600))))
        #expect(check(.automatic, pausedUntil: .distantFuture) == .failure(.paused(until: nil)))
        #expect(check(.automatic, pausedUntil: now.addingTimeInterval(-1)) == .success(candidate))
    }

    @Test func onlyRecommendationsTrigger() {
        #expect(check(.automatic, .evaluating(candidate, 1)) == .failure(.noRecommendation))
        #expect(check(.automatic, .stay("Healthy")) == .failure(.noRecommendation))
    }

    @Test func limitsAttemptsPerWindow() {
        let attempts = [now.addingTimeInterval(-1700), now.addingTimeInterval(-600), now.addingTimeInterval(-60)]
        #expect(check(.automatic, attempts: attempts) == .failure(.rateLimited(until: now.addingTimeInterval(100))))
        #expect(check(.automatic, attempts: Array(attempts.dropFirst()) + [now.addingTimeInterval(-1900)]) == .success(candidate))
    }

    @Test func requiresTheManualSwitchingEligibility() {
        #expect(check(.automatic, ineligible: .candidateCopy) == .failure(.ineligible(.candidateCopy)))
        #expect(check(.automatic, ineligible: .vpn) == .failure(.ineligible(.vpn)))
    }

    @Test func leavesReconnectingToMacOS() {
        for mode in [SwitchingMode.stayConnected, .automatic] {
            let result = AutomaticSwitching.check(mode: mode, decision: .recommend(candidate, improvement: nil), currentRSSI: nil,
                                                  policy: SwitchingPolicy(), pausedUntil: nil, attempts: [], connected: false,
                                                  now: now, eligibility: { _ in nil })
            #expect(result == .failure(.disconnected))
        }
    }

    @Test func aUserNetworkChangeHoldsForFiveMinutes() {
        let chosen = now.addingTimeInterval(-120)
        #expect(check(.automatic, userChoiceAt: chosen) == .failure(.userChoice(until: chosen.addingTimeInterval(300))))
        #expect(check(.stayConnected, rssi: -80, userChoiceAt: chosen) == .failure(.userChoice(until: chosen.addingTimeInterval(300))))
        #expect(check(.automatic, userChoiceAt: now.addingTimeInterval(-301)) == .success(candidate))
    }
}
