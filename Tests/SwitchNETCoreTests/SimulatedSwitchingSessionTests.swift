import Foundation
import SwitchNETCore
import Testing

struct SimulatedSwitchingSessionTests {
    private let previous = NetworkID(ssid: Data("Previous".utf8), security: 4)
    private let candidate = NetworkID(ssid: Data("Candidate".utf8), security: 4)
    private let manual = NetworkID(ssid: Data("Manual".utf8), security: 4)

    @Test func acceptsLocalConnectivityEvenWhenInternetEndpointIsUnavailable() async {
        let session = SimulatedSwitchingSession(currentNetwork: previous)
        var conditions = SimulatedSwitchingSession.Conditions()
        conditions.internet = .unavailable
        let result = await session.switchNetwork(to: candidate, known: [previous, candidate],
                                                policy: SwitchingPolicy(), vpnStatus: .notDetected, conditions: conditions)
        #expect(result.outcome == .accepted(.unavailable))
        #expect(result.events.contains(.verifiedLocalConnectivity))
        #expect(!result.events.contains(.requestedRestoration))
        #expect(await session.currentNetwork == candidate)
    }

    @Test func failuresHaveDistinctCausesAndRestorePreviousNetwork() async {
        var association = SimulatedSwitchingSession.Conditions()
        association.associationSucceeds = false
        var verification = SimulatedSwitchingSession.Conditions()
        verification.associationVerifies = false
        var local = SimulatedSwitchingSession.Conditions()
        local.localConnectivityWorks = false
        for (conditions, failure) in [(association, SimulatedSwitchingSession.Failure.association),
                                      (verification, .associationVerification), (local, .localConnectivity)] {
            let session = SimulatedSwitchingSession(currentNetwork: previous)
            let result = await session.switchNetwork(to: candidate, known: [previous, candidate], policy: SwitchingPolicy(),
                                                    vpnStatus: .notDetected, conditions: conditions)
            #expect(result.outcome == .failed(failure, .restored))
            #expect(result.events.last == .restoredPreviousConnection)
            #expect(await session.currentNetwork == previous)
        }
    }

    @Test func reportsFailedRestorationAndAllowsARetry() async {
        let session = SimulatedSwitchingSession(currentNetwork: previous)
        var conditions = SimulatedSwitchingSession.Conditions()
        conditions.localConnectivityWorks = false
        conditions.restorationWorks = false
        let result = await session.switchNetwork(to: candidate, known: [previous, candidate], policy: SwitchingPolicy(),
                                                vpnStatus: .notDetected, conditions: conditions)
        #expect(result.outcome == .failed(.localConnectivity, .restorationFailed))
        #expect(await session.currentNetwork == nil)
        let retry = await session.switchNetwork(to: candidate, known: [candidate],
                                               policy: SwitchingPolicy(), vpnStatus: .notDetected)
        #expect(retry.outcome == .accepted(.available))
    }

    @Test func rejectsUnknownExcludedLocalOnlyAndVPNBlockedCandidates() async {
        let session = SimulatedSwitchingSession(currentNetwork: previous)
        let unknown = await session.switchNetwork(to: candidate, known: [previous], policy: SwitchingPolicy(), vpnStatus: .notDetected)
        #expect(unknown.outcome == .rejected(.unknownNetwork))
        var policy = SwitchingPolicy()
        policy.excluded.insert(candidate)
        let excluded = await session.switchNetwork(to: candidate, known: [candidate], policy: policy, vpnStatus: .notDetected)
        #expect(excluded.outcome == .rejected(.excluded))
        policy.excluded.removeAll()
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: candidate)
        let local = await session.switchNetwork(to: candidate, known: [candidate], policy: policy, vpnStatus: .notDetected)
        #expect(local.outcome == .rejected(.differentNetworkUse))
        let vpn = await session.switchNetwork(to: candidate, known: [candidate], policy: SwitchingPolicy(), vpnStatus: .possible)
        #expect(vpn.outcome == .rejected(.vpnPolicy))
        #expect(await session.currentNetwork == previous)
    }

    @Test func manualOverrideWinsAndConcurrentSwitchIsRejected() async throws {
        let session = SimulatedSwitchingSession(currentNetwork: previous)
        var conditions = SimulatedSwitchingSession.Conditions()
        conditions.stepDelay = .milliseconds(50)
        let attempt = Task {
            await session.switchNetwork(to: candidate, known: [previous, candidate], policy: SwitchingPolicy(),
                                        vpnStatus: .notDetected, conditions: conditions)
        }
        // Wait until the first request owns the transaction rather than relying on scheduling order.
        var concurrentOutcome: SimulatedSwitchingSession.Outcome?
        for _ in 0 ..< 100 {
            let result = await session.switchNetwork(to: manual, known: [], policy: SwitchingPolicy(), vpnStatus: .notDetected)
            concurrentOutcome = result.outcome
            if result.outcome == .busy { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(concurrentOutcome == .busy)
        await session.userChangedConnection(to: manual)
        let result = await attempt.value
        #expect(result.outcome == .supersededByUser)
        #expect(!result.events.contains(.requestedRestoration))
        #expect(await session.currentNetwork == manual)
    }

    @Test func cancellingDuringValidationRestoresAndReleasesTransaction() async throws {
        let session = SimulatedSwitchingSession(currentNetwork: previous)
        var conditions = SimulatedSwitchingSession.Conditions()
        conditions.stepDelay = .milliseconds(30)
        let attempt = Task {
            await session.switchNetwork(to: candidate, known: [previous, candidate], policy: SwitchingPolicy(),
                                        vpnStatus: .notDetected, conditions: conditions)
        }
        for _ in 0 ..< 100 {
            if await session.currentNetwork == candidate { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await session.currentNetwork == candidate)
        attempt.cancel()
        let result = await attempt.value
        #expect(result.outcome == .failed(.cancelled, .restored))
        #expect(await session.currentNetwork == previous)
    }

    @Test func reportsWhenThereIsNoEligiblePreviousNetworkToRestore() async {
        var conditions = SimulatedSwitchingSession.Conditions()
        conditions.associationSucceeds = false
        let disconnected = SimulatedSwitchingSession(currentNetwork: nil)
        let recovery = await disconnected.switchNetwork(to: candidate, known: [candidate], policy: SwitchingPolicy(),
                                                        vpnStatus: .notDetected, conditions: conditions)
        #expect(recovery.outcome == .failed(.association, .noPreviousConnection))
        #expect(!recovery.events.contains(.requestedRestoration))
        let unavailable = SimulatedSwitchingSession(currentNetwork: previous)
        let result = await unavailable.switchNetwork(to: candidate, known: [candidate], policy: SwitchingPolicy(),
                                                     vpnStatus: .notDetected, conditions: conditions)
        #expect(result.outcome == .failed(.association, .previousNetworkUnavailable))
        #expect(!result.events.contains(.requestedRestoration))
        #expect(await unavailable.currentNetwork == nil)
    }

    @Test func localOnlyNetworkCanBeAcceptedWithoutInternetMeasurements() async {
        let session = SimulatedSwitchingSession(currentNetwork: previous)
        var policy = SwitchingPolicy()
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: previous)
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: candidate)
        var conditions = SimulatedSwitchingSession.Conditions()
        conditions.internet = .unknown
        let result = await session.switchNetwork(to: candidate, known: [previous, candidate], policy: policy,
                                                vpnStatus: .notDetected, conditions: conditions)
        #expect(result.outcome == .accepted(.unknown))
        #expect(await session.currentNetwork == candidate)
    }
}
