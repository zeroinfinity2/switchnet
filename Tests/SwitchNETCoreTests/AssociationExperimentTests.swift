import Foundation
import Testing
@testable import SwitchNETCore

private let home = NetworkID(ssid: Data("Home".utf8), security: 4)
private let office = NetworkID(ssid: Data("Office".utf8), security: 4)
private let other = NetworkID(ssid: Data("Other".utf8), security: 4)
private let configured = LocalNetworkStatus.evaluate(connected: true, addresses: [.ipv4(192, 168, 1, 20)], hasRouter: true)
private let selfAssigned = LocalNetworkStatus.evaluate(connected: true, addresses: [.ipv4(169, 254, 3, 4)], hasRouter: false)

/// Scripted host: each association call returns the next attempt and moves the link as described.
private actor FakeController: AssociationController {
    struct Join { var attempt: AssociationAttempt; var landsOn: NetworkID?? }
    var current: NetworkID?
    var joins: [Join]
    var local: LocalNetworkStatus
    var requests: [(NetworkID, AssociationCredentialSource)] = []
    var onAssociate: (@Sendable () async -> Void)?
    /// Where macOS lands by itself after this many link reads with no connection.
    var reconnect: (after: Int, to: NetworkID)?
    /// Where macOS lands after a Wi-Fi restart. nil: the restart fails. .some(nil): nothing reconnects.
    var restartLandsOn: NetworkID??
    var restarts = 0
    var radioOff = false

    init(current: NetworkID?, joins: [Join], local: LocalNetworkStatus = configured) {
        self.current = current
        self.joins = joins
        self.local = local
    }

    func setOnAssociate(_ action: @escaping @Sendable () async -> Void) { onAssociate = action }

    func associate(to network: NetworkID, using source: AssociationCredentialSource) async -> AssociationAttempt {
        requests.append((network, source))
        await onAssociate?()
        let join = joins.isEmpty ? Join(attempt: .requested, landsOn: .some(network)) : joins.removeFirst()
        if let landsOn = join.landsOn { current = landsOn }
        return join.attempt
    }

    func setReconnect(after reads: Int, to network: NetworkID) { reconnect = (reads, network) }
    func setRestart(landsOn network: NetworkID?) { restartLandsOn = .some(network) }
    func turnRadioOff() { radioOff = true }
    func restartCount() -> Int { restarts }

    func restartWiFi() -> Bool {
        restarts += 1
        guard let landsOn = restartLandsOn else { return false }
        current = landsOn
        return true
    }

    func link() -> Link {
        if radioOff { return Link(state: .disabled) }
        if current == nil, let (reads, network) = reconnect {
            if reads <= 0 { current = network; reconnect = nil } else { reconnect = (reads - 1, network) }
        }
        return Link(state: current == nil ? .disconnected : .connected, network: current, bssid: current == nil ? nil : "aa:bb")
    }

    func localNetwork() -> LocalNetworkStatus { local }
    func requestCount() -> Int { requests.count }
    func lastSource() -> AssociationCredentialSource? { requests.last?.1 }
}

private func fastTiming() -> AssociationExperiment.Timing {
    var timing = AssociationExperiment.Timing()
    timing.verification = .milliseconds(30)
    timing.localConfiguration = .milliseconds(30)
    timing.poll = .milliseconds(5)
    timing.busyRetries = [.milliseconds(5), .milliseconds(5)]
    timing.reconnection = .milliseconds(30)
    timing.restart = .milliseconds(30)
    return timing
}

private func run(_ controller: FakeController, guardrails: @escaping @Sendable () async -> Bool = { true })
    async -> AssociationExperiment.Result {
    await AssociationExperiment(controller: controller, timing: fastTiming())
        .run(previous: home, candidate: office, source: .systemManaged, restorationSource: .storedCopy,
             guardrails: guardrails)
}

@Suite struct AssociationExperimentTests {
    @Test func acceptsVerifiedCandidateWithLocalConfiguration() async {
        let controller = FakeController(current: home, joins: [])
        let result = await run(controller)
        #expect(result.outcome == .accepted(bssid: "aa:bb", local: configured))
        #expect(await controller.requestCount() == 1)
    }

    @Test func refusesWhenConnectionAlreadyChanged() async {
        let controller = FakeController(current: other, joins: [])
        #expect(await run(controller).outcome == .connectionChanged)
        #expect(await controller.requestCount() == 0)
    }

    @Test func guardrailBeforeJoinPreventsAssociation() async {
        let controller = FakeController(current: home, joins: [])
        #expect(await run(controller, guardrails: { false }).outcome == .failed(.guardrail, .notAttempted))
        #expect(await controller.requestCount() == 0)
    }

    @Test func associationErrorThatKeepsPreviousNeedsNoRestoration() async {
        let error = AssociationAttempt.failed(domain: "com.apple.coreWLAN.error", code: -3900)
        let controller = FakeController(current: home, joins: [.init(attempt: error, landsOn: nil)])
        #expect(await run(controller).outcome == .failed(.association(error), .previousConnectionRetained))
        #expect(await controller.requestCount() == 1)
    }

    @Test func associationErrorThatDropsLinkRestoresWithRestorationSource() async {
        let error = AssociationAttempt.failed(domain: "com.apple.coreWLAN.error", code: -3905)
        let controller = FakeController(current: home, joins: [.init(attempt: error, landsOn: .some(nil)),
                                                               .init(attempt: .requested, landsOn: .some(home))])
        let result = await run(controller)
        #expect(result.outcome == .failed(.association(error), .restored))
        #expect(result.steps.contains(.verifiedRestoration))
        #expect(await controller.lastSource() == .storedCopy)
    }

    @Test func unverifiedCandidateTriggersRestoration() async {
        let controller = FakeController(current: home, joins: [.init(attempt: .requested, landsOn: .some(nil)),
                                                               .init(attempt: .requested, landsOn: .some(home))])
        #expect(await run(controller).outcome == .failed(.verification, .restored))
    }

    @Test func selfAssignedCandidateIsRolledBack() async {
        let controller = FakeController(current: home, joins: [], local: selfAssigned)
        #expect(await run(controller).outcome == .failed(.localConfiguration(.selfAssigned), .restored))
        #expect(await controller.requestCount() == 2)
    }

    @Test func failedRestorationIsReported() async {
        let error = AssociationAttempt.failed(domain: "com.apple.coreWLAN.error", code: -3906)
        let controller = FakeController(current: home, joins: [.init(attempt: .requested, landsOn: .some(nil)),
                                                               .init(attempt: error, landsOn: nil)])
        #expect(await run(controller).outcome == .failed(.verification, .restorationFailed(error)))
    }

    @Test func userChoiceIsNeverOverridden() async {
        let controller = FakeController(current: home, joins: [.init(attempt: .requested, landsOn: .some(other))])
        let result = await run(controller)
        #expect(result.outcome == .supersededByUser)
        #expect(await controller.requestCount() == 1)
    }

    @Test func guardrailAfterBlockingCallSkipsRestoration() async {
        let controller = FakeController(current: home, joins: [.init(attempt: .requested, landsOn: .some(nil))])
        let calls = Counter()
        let result = await run(controller, guardrails: { await calls.next() == 1 })
        #expect(result.outcome == .failed(.guardrail, .notAttempted))
        #expect(await controller.requestCount() == 1)
    }

    @Test func stopDuringBlockingCallTakesEffectAfterItReturns() async {
        let controller = FakeController(current: home, joins: [])
        let experiment = AssociationExperiment(controller: controller, timing: fastTiming())
        await controller.setOnAssociate { await experiment.requestStop() }
        let result = await experiment.run(previous: home, candidate: office, source: .storedCopy,
                                          restorationSource: .systemManaged, guardrails: { true })
        #expect(result.outcome == .failed(.stopped, .restored))
        #expect(result.steps.contains(.stopRequested))
    }

    @Test func busyInterfaceIsRetriedThenJoins() async {
        let busy = AssociationAttempt.failed(domain: NSPOSIXErrorDomain, code: 16)
        let controller = FakeController(current: home, joins: [.init(attempt: busy, landsOn: nil)])
        let result = await run(controller)
        #expect(result.outcome == .accepted(bssid: "aa:bb", local: configured))
        #expect(result.steps.contains(.interfaceBusyRetry(1)))
        #expect(await controller.requestCount() == 2)
    }

    @Test func persistentBusyStopsAfterBoundedRetries() async {
        let busy = AssociationAttempt.failed(domain: NSPOSIXErrorDomain, code: 16)
        let controller = FakeController(current: home, joins: Array(repeating: .init(attempt: busy, landsOn: nil), count: 5))
        let result = await run(controller)
        #expect(result.outcome == .failed(.association(busy), .previousConnectionRetained))
        #expect(result.steps.filter { if case .interfaceBusyRetry = $0 { true } else { false } }.count == 2)
        #expect(await controller.requestCount() == 3)
    }

    @Test func otherErrorsAreNotRetried() async {
        let error = AssociationAttempt.failed(domain: "com.apple.coreWLAN.error", code: -3900)
        let controller = FakeController(current: home, joins: [.init(attempt: error, landsOn: nil)])
        _ = await run(controller)
        #expect(await controller.requestCount() == 1)
    }

    @Test func concurrentRunIsBusy() async {
        let controller = FakeController(current: home, joins: [])
        let experiment = AssociationExperiment(controller: controller, timing: fastTiming())
        await controller.setOnAssociate {
            let second = await experiment.run(previous: home, candidate: office, source: .systemManaged,
                                              restorationSource: .systemManaged, guardrails: { true })
            #expect(second.outcome == .busy)
        }
        _ = await experiment.run(previous: home, candidate: office, source: .systemManaged,
                                 restorationSource: .systemManaged, guardrails: { true })
    }
}

private actor Counter {
    private var value = 0
    func next() -> Int { value += 1; return value }
}

@Suite struct DisconnectedAssociationTests {
    private func runDisconnected(_ controller: FakeController) async -> AssociationExperiment.Result {
        await AssociationExperiment(controller: controller, timing: fastTiming())
            .run(previous: nil, candidate: office, source: .storedCopy, restorationSource: .storedCopy, guardrails: { true })
    }

    @Test func joinsFromNoConnection() async {
        let controller = FakeController(current: nil, joins: [])
        let result = await runDisconnected(controller)
        #expect(result.outcome == .accepted(bssid: "aa:bb", local: configured))
        #expect(result.steps.first == .confirmedNoConnection)
    }

    @Test func aFailedJoinFromNoConnectionRestoresNothing() async {
        let controller = FakeController(current: nil, joins: [.init(attempt: .failed(domain: "test", code: 1), landsOn: nil)])
        let result = await runDisconnected(controller)
        #expect(result.outcome == .failed(.association(.failed(domain: "test", code: 1)), .notAttempted))
        #expect(await controller.requestCount() == 1)
    }

    @Test func refusesWhenAConnectionAppearedFirst() async {
        let controller = FakeController(current: home, joins: [])
        #expect(await runDisconnected(controller).outcome == .connectionChanged)
        #expect(await controller.requestCount() == 0)
    }
}

/// Manual switches may start without a stored copy of the current network; macOS then does the reconnecting.
@Suite struct ReconnectThroughMacOSTests {
    private let wrongPassword = AssociationAttempt.failed(domain: "com.apple.wifi.apple80211API.error", code: -3900)

    private func run(_ controller: FakeController, guardrails: @escaping @Sendable () async -> Bool = { true })
        async -> AssociationExperiment.Result {
        await AssociationExperiment(controller: controller, timing: fastTiming())
            .run(previous: home, candidate: office, source: .storedCopy, restorationSource: nil, guardrails: guardrails)
    }

    private func droppedLink() -> FakeController {
        FakeController(current: home, joins: [.init(attempt: wrongPassword, landsOn: .some(nil))])
    }

    @Test func waitsForMacOSAfterAFailedJoinWithoutJoiningAgain() async {
        let controller = droppedLink()
        await controller.setReconnect(after: 2, to: home)
        let result = await run(controller)
        #expect(result.outcome == .failed(.association(wrongPassword), .restored))
        #expect(result.steps.suffix(2) == [.waitingForMacOS, .verifiedRestoration])
        #expect(await controller.requestCount() == 1)
        #expect(await controller.restartCount() == 0)
    }

    @Test func restartsWiFiOnceWhenMacOSDoesNotReconnect() async {
        let controller = droppedLink()
        await controller.setRestart(landsOn: home)
        let result = await run(controller)
        #expect(result.outcome == .failed(.association(wrongPassword), .restored))
        #expect(result.steps.contains(.restartedWiFi))
        #expect(await controller.restartCount() == 1)
    }

    @Test func aCandidateWithoutLocalIPIsLeftThroughARestart() async {
        let controller = FakeController(current: home, joins: [], local: selfAssigned)
        await controller.setRestart(landsOn: home)
        let result = await run(controller)
        #expect(result.outcome == .failed(.localConfiguration(.selfAssigned), .restored))
        #expect(!result.steps.contains(.waitingForMacOS))
        #expect(await controller.restartCount() == 1)
    }

    @Test func reportsWhenMacOSPicksTheFailedCandidateAgain() async {
        let controller = FakeController(current: home, joins: [], local: selfAssigned)
        await controller.setRestart(landsOn: office)
        #expect(await run(controller).outcome == .failed(.localConfiguration(.selfAssigned), .leftOnCandidate))
        #expect(await controller.restartCount() == 1)
    }

    @Test func doesNotRestartWhenMacOSJoinedTheCandidateItself() async {
        let controller = droppedLink()
        await controller.setReconnect(after: 2, to: office)
        #expect(await run(controller).outcome == .failed(.association(wrongPassword), .leftOnCandidate))
        #expect(await controller.restartCount() == 0)
    }

    @Test func reportsWhenNothingReconnects() async {
        let failedRestart = droppedLink()
        #expect(await run(failedRestart).outcome == .failed(.association(wrongPassword), .notReconnected))
        let noNetwork = droppedLink()
        await noNetwork.setRestart(landsOn: nil)
        #expect(await run(noNetwork).outcome == .failed(.association(wrongPassword), .notReconnected))
        #expect(await noNetwork.restartCount() == 1)
    }

    @Test func anotherNetworkIsNeverOverridden() async {
        let controller = droppedLink()
        await controller.setReconnect(after: 2, to: other)
        #expect(await run(controller).outcome == .supersededByUser)
        #expect(await controller.restartCount() == 0)
    }

    @Test func neverTurnsWiFiBackOnAfterTheUserTurnedItOff() async {
        let controller = droppedLink()
        await controller.setOnAssociate { await controller.turnRadioOff() }
        await controller.setRestart(landsOn: home)
        #expect(await run(controller).outcome == .failed(.association(wrongPassword), .notReconnected))
        #expect(await controller.restartCount() == 0)
    }

    @Test func guardrailsAreCheckedAgainBeforeARestart() async {
        let controller = droppedLink()
        await controller.setRestart(landsOn: home)
        let calls = Counter()
        // Before the join, after it, then before the restart.
        let result = await run(controller, guardrails: { await calls.next() < 3 })
        #expect(result.outcome == .failed(.guardrail, .notAttempted))
        #expect(await controller.restartCount() == 0)
    }

    @Test func aConnectionThatWasKeptNeedsNoReconnect() async {
        let controller = FakeController(current: home, joins: [.init(attempt: wrongPassword, landsOn: nil)])
        #expect(await run(controller).outcome == .failed(.association(wrongPassword), .previousConnectionRetained))
        #expect(await controller.restartCount() == 0)
    }
}
