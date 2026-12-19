import Foundation
import SwitchNETCore
import Testing

struct RecommendationAlertGateTests {
    private let current = NetworkID(ssid: Data("Office".utf8), security: 4)
    private let next = NetworkID(ssid: Data("Other office".utf8), security: 4)
    private let now = Date(timeIntervalSince1970: 1_760_000_000)

    @Test func onlyQualifiedRecommendationsStartAnAlertEpisode() {
        var gate = RecommendationAlertGate()
        #expect(gate.observe(.evaluating(current, 1)) == false)
        #expect(!gate.isReady(at: now))
        #expect(gate.observe(.recommend(current, improvement: 12, basis: .phyRate)) == true)
        #expect(gate.isReady(at: now))
        gate.markScheduled(at: now)
        #expect(gate.observe(.recommend(current, improvement: 17, basis: .gatewayLatency)) == false)
        #expect(!gate.isReady(at: now.addingTimeInterval(5)))
        #expect(gate.observe(.stay("Keep the current connection.")) == true)
        #expect(gate.candidate == nil)
    }

    @Test func cooldownLimitsDifferentCandidatesAndSurvivesRestart() {
        var gate = RecommendationAlertGate(lastAlert: now)
        #expect(gate.observe(.recommend(next, improvement: 19, basis: .phyRate)) == true)
        #expect(!gate.isReady(at: now.addingTimeInterval(-1)))
        #expect(!gate.isReady(at: now.addingTimeInterval(RecommendationAlertGate.cooldown - 1)))
        #expect(gate.observe(.recommend(current, improvement: 12, basis: .phyRate)) == true)
        #expect(gate.isReady(at: now.addingTimeInterval(RecommendationAlertGate.cooldown)))
    }

    @Test func sameRecommendationIsANewEpisodeAfterWithdrawal() {
        var gate = RecommendationAlertGate()
        #expect(gate.observe(.recommend(current, improvement: nil)) == true)
        gate.markScheduled(at: now)
        #expect(gate.observe(.recommend(current, improvement: 14, basis: .phyRate)) == false)
        #expect(gate.observe(.waiting("Refreshing.")) == true)
        #expect(gate.observe(.recommend(current, improvement: 14, basis: .phyRate)) == true)
        #expect(gate.isReady(at: now.addingTimeInterval(RecommendationAlertGate.cooldown)))
    }
}
