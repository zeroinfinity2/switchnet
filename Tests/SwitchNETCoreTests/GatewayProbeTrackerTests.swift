import Testing
@testable import SwitchNETCore

@Suite struct GatewayProbeTrackerTests {
    @Test func immediateStatesDecideAtOnce() {
        var tracker = GatewayProbeTracker()
        #expect(tracker.observe(.ready) == .connected)
        tracker = GatewayProbeTracker()
        #expect(tracker.observe(.refused) == .portRefused)
        tracker = GatewayProbeTracker()
        #expect(tracker.observe(.failed) == .failed)
        tracker = GatewayProbeTracker()
        #expect(tracker.observe(.cancelled) == .cancelled)
    }

    @Test func blockedWhenWaitingStarts() {
        var tracker = GatewayProbeTracker()
        #expect(tracker.observe(.waiting(localNetworkBlocked: true)) == .localNetworkDenied)
    }

    @Test func blockArrivingAsPathUpdateWhileWaiting() {
        var tracker = GatewayProbeTracker()
        #expect(tracker.observe(.waiting(localNetworkBlocked: false)) == nil)
        #expect(tracker.observe(.path(localNetworkBlocked: true)) == .localNetworkDenied)
    }

    @Test func blockedPathBeforeWaitingDecidesWhenWaitingStarts() {
        var tracker = GatewayProbeTracker()
        #expect(tracker.observe(.path(localNetworkBlocked: true)) == nil)
        #expect(tracker.observe(.waiting(localNetworkBlocked: false)) == .localNetworkDenied)
    }

    @Test func failureAfterBlockReportsBlock() {
        var tracker = GatewayProbeTracker()
        _ = tracker.observe(.path(localNetworkBlocked: true))
        #expect(tracker.observe(.failed) == .localNetworkDenied)
    }

    @Test func timeoutDistinguishesBlockFromSilence() {
        var silent = GatewayProbeTracker()
        _ = silent.observe(.waiting(localNetworkBlocked: false))
        #expect(silent.outcomeAtTimeout(localNetworkBlocked: false) == .timedOut)
        var blockedAtLimit = GatewayProbeTracker()
        #expect(blockedAtLimit.outcomeAtTimeout(localNetworkBlocked: true) == .localNetworkDenied)
        var blockedEarlier = GatewayProbeTracker()
        _ = blockedEarlier.observe(.path(localNetworkBlocked: true))
        #expect(blockedEarlier.outcomeAtTimeout(localNetworkBlocked: false) == .localNetworkDenied)
    }

    @Test func guidanceCoversActionableOutcomes() {
        #expect(ConnectivityCheck(target: .gateway, outcome: .localNetworkDenied).guidance?.contains("Local Network") == true)
        #expect(ConnectivityCheck(target: .gateway, outcome: .timedOut).guidance != nil)
        #expect(ConnectivityCheck(target: .httpsEndpoint, outcome: .timedOut).guidance == nil)
        #expect(ConnectivityCheck(target: .gateway, outcome: .connected).guidance == nil)
    }
}
