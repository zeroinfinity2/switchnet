import Foundation
import SwitchNETCore
import Testing

private actor RecordingCredentialProbe: SavedCredentialProbe {
    let outcome: CredentialAccessResult
    private(set) var domains: [CredentialDomain] = []
    init(_ outcome: CredentialAccessResult) { self.outcome = outcome }
    func check(network: NetworkID, domain: CredentialDomain) -> CredentialAccessResult {
        domains.append(domain)
        return outcome
    }
}

private actor BlockingCredentialProbe: SavedCredentialProbe {
    private var started = false
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private var resultWaiter: CheckedContinuation<CredentialAccessResult, Never>?

    func check(network: NetworkID, domain: CredentialDomain) async -> CredentialAccessResult {
        started = true
        startedWaiter?.resume()
        startedWaiter = nil
        return await withCheckedContinuation { resultWaiter = $0 }
    }

    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { startedWaiter = $0 } }
    }

    func finish() {
        resultWaiter?.resume(returning: .denied)
        resultWaiter = nil
    }
}

struct SavedCredentialAccessTests {
    private let network = NetworkID(ssid: Data("Saved".utf8), security: 4)

    @Test func simulationHasNoCredentialProvider() async {
        let access = SavedCredentialAccess(probe: nil)
        let result = await access.check(network: network, domain: .system, known: [network],
                                        eligible: [network], excluded: [])
        #expect(result == .unavailable)
    }

    @Test func unknownExcludedAndUnsupportedNetworksNeverReachTheProbe() async {
        let probe = RecordingCredentialProbe(.available)
        let access = SavedCredentialAccess(probe: probe)
        let unknown = await access.check(network: network, domain: .user, known: [], eligible: [network], excluded: [])
        let excluded = await access.check(network: network, domain: .user, known: [network], eligible: [network], excluded: [network])
        let unsupported = await access.check(network: network, domain: .user, known: [network], eligible: [], excluded: [])
        #expect(unknown == .unknownNetwork)
        #expect(excluded == .excluded)
        #expect(unsupported == .unsupportedNetwork)
        #expect(await probe.domains.isEmpty)
    }

    @Test func returnsSanitizedOutcomesWithoutRetryingOtherDomains() async {
        for outcome in [CredentialAccessResult.available, .notFound, .denied, .cancelled,
                        .interactionUnavailable, .noCredentialReturned, .failed(-999)] {
            let probe = RecordingCredentialProbe(outcome)
            let access = SavedCredentialAccess(probe: probe)
            let result = await access.check(network: network, domain: .user, known: [network], eligible: [network], excluded: [])
            #expect(result == outcome)
            #expect(await probe.domains == [.user])
            let second = await access.check(network: network, domain: .system, known: [network], eligible: [network], excluded: [])
            #expect(second == outcome)
            #expect(await probe.domains == [.user, .system])
        }
    }

    @Test func aPendingAuthorizationBlocksConcurrentLookups() async {
        let probe = BlockingCredentialProbe()
        let access = SavedCredentialAccess(probe: probe)
        let first = Task {
            await access.check(network: network, domain: .user, known: [network], eligible: [network], excluded: [])
        }
        await probe.waitUntilStarted()
        let second = await access.check(network: network, domain: .system, known: [network], eligible: [network], excluded: [])
        #expect(second == .busy)
        await probe.finish()
        #expect(await first.value == .denied)
    }
}
