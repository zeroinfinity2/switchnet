import Foundation
import Testing
@testable import SwitchNETCore

@Suite struct PlainLanguageTests {
    @Test func signalWordsAgreeWithTheWeakThreshold() {
        #expect(SignalQuality(rssi: -45, weakThreshold: -67) == .strong)
        #expect(SignalQuality(rssi: -67, weakThreshold: -67) == .good)
        #expect(SignalQuality(rssi: -68, weakThreshold: -67) == .weak)
        #expect(SignalQuality(rssi: -85, weakThreshold: -67) == .veryWeak)
        // A stricter threshold wins over the fixed "strong" level.
        #expect(SignalQuality(rssi: -50, weakThreshold: -45) == .weak)
    }

    @Test func aWrongPasswordIsExplainedWithoutACode() throws {
        let attempt = AssociationAttempt.failed(domain: "com.apple.wifi.apple80211API.error", code: -3925)
        let outcome = AssociationExperiment.Outcome.failed(.association(attempt), .restored)
        #expect(SwitchFailureText.message(outcome, network: "Home")
            == "Couldn’t switch to Home because the password saved in SwitchNET may be wrong. You’re back on your previous network.")
        #expect(SwitchFailureText.code(outcome) == -3925)
        #expect(SwitchFailureText.suggestsWrongPassword(outcome))
        #expect(!SwitchFailureText.suggestsWrongPassword(.failed(.verification, .restored)))
    }

    @Test func noFailureMessageShowsTechnicalText() {
        let failures: [AssociationExperiment.Failure] = [
            .association(.networkNotFound), .association(.storedCopyUnavailable(nil)), .association(.storedCopyUnavailable(-25308)),
            .association(.failed(domain: NSPOSIXErrorDomain, code: 16)), .association(.failed(domain: "com.apple.wifi", code: -3900)),
            .verification, .localConfiguration(.selfAssigned), .stopped, .guardrail]
        let recoveries: [AssociationExperiment.Recovery] = [
            .restored, .previousConnectionRetained, .restorationFailed(.requested), .notAttempted, .leftOnCandidate, .notReconnected]
        for failure in failures {
            for recovery in recoveries {
                let text = SwitchFailureText.message(.failed(failure, recovery), network: "Home") ?? ""
                #expect(!text.contains("com.apple") && !text.contains("-3900") && !text.contains("OSStatus"))
                #expect(text.hasSuffix(".") && !text.contains(".."))
            }
        }
        #expect(SwitchFailureText.message(.accepted(bssid: nil, local: .unavailable), network: "Home") == nil)
    }

    @Test func aRefusedPortStillMeansTheRouterAnswered() {
        #expect(ConnectivityCheck(target: .gateway, outcome: .portRefused, milliseconds: 11, tcpPort: 443).plainSummary
            == "Your router responded in 11 ms.")
        #expect(ConnectivityCheck(target: .gateway, outcome: .timedOut).plainSummary == "Your router didn’t respond.")
    }

    @Test func historyKeepsProblemsAndSwitchesVisible() {
        func event(_ kind: ConnectionHistory.Event.Kind, local: LocalNetworkStatus? = nil) -> ConnectionHistory.Event {
            ConnectionHistory.Event(date: .now, kind: kind, summary: "", localNetwork: local)
        }
        let selfAssigned = LocalNetworkStatus.evaluate(connected: true, addresses: [.ipv4(169, 254, 3, 4)], hasRouter: false)
        #expect(!event(.localNetworkChanged, local: selfAssigned).isTechnical)
        #expect(event(.localNetworkChanged).isTechnical)
        #expect(!event(.automaticSwitch).isTechnical)
        #expect(event(.routeAvailable).isTechnical)
    }
}
