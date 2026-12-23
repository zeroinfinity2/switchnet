import Foundation
import SwitchNETCore
import Testing

private actor RecordingVault: NetworkCredentialVault {
    private(set) var requests: [StoredCredentialRequest] = []
    func perform(_ request: StoredCredentialRequest, consent: CredentialStorageConsent) -> StoredCredentialResult {
        requests.append(request)
        return consent.isRevoked ? .cancelled : .removed
    }
}

private actor WaitingVault: NetworkCredentialVault {
    private var started = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var finishWaiter: CheckedContinuation<Void, Never>?

    func perform(_ request: StoredCredentialRequest, consent: CredentialStorageConsent) async -> StoredCredentialResult {
        started = true
        startWaiter?.resume()
        startWaiter = nil
        await withCheckedContinuation { finishWaiter = $0 }
        return consent.isRevoked ? .cancelled : .stored
    }
    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { startWaiter = $0 } }
    }
    func finish() { finishWaiter?.resume(); finishWaiter = nil }
}

struct OptInCredentialStoreTests {
    private let network = NetworkID(ssid: Data("Saved".utf8), security: 4)

    @Test func missingProviderCannotStoreOrReadAnything() async {
        let store = OptInCredentialStore(vault: nil)
        for request in [StoredCredentialRequest.list, .needingPermission, .importFrom(network, .system), .verify(network), .remove(network)] {
            let result = await store.perform(request, known: [network], eligible: [network], excluded: [],
                                             consent: CredentialStorageConsent())
            #expect(result == .unavailable)
        }
    }

    @Test func importRequiresKnownEligibleAndIncludedNetwork() async {
        let vault = RecordingVault()
        let store = OptInCredentialStore(vault: vault)
        let unknown = await store.perform(.importFrom(network, .system), known: [], eligible: [network], excluded: [], consent: CredentialStorageConsent())
        let excluded = await store.perform(.importFrom(network, .system), known: [network], eligible: [network], excluded: [network], consent: CredentialStorageConsent())
        let unsupported = await store.perform(.importFrom(network, .system), known: [network], eligible: [], excluded: [], consent: CredentialStorageConsent())
        #expect(unknown == .unknownNetwork)
        #expect(excluded == .excluded)
        #expect(unsupported == .unsupportedNetwork)
        #expect(await vault.requests.isEmpty)
    }

    @Test func revocationBeforeAndDuringAnOperationIsVisibleToTheVault() async {
        let vault = WaitingVault()
        let store = OptInCredentialStore(vault: vault)
        let consent = CredentialStorageConsent()
        let first = Task {
            await store.perform(.importFrom(network, .system), known: [network], eligible: [network], excluded: [], consent: consent)
        }
        await vault.waitUntilStarted()
        let overlapping = await store.perform(.verify(network), known: [], eligible: [], excluded: [], consent: CredentialStorageConsent())
        #expect(overlapping == .busy)
        consent.revoke()
        await vault.finish()
        #expect(await first.value == .cancelled)
        let second = await store.perform(.importFrom(network, .system), known: [network], eligible: [network], excluded: [], consent: consent)
        #expect(second == .cancelled)
    }

    @Test func removingACopyRemainsPossibleAfterForgettingOrExcludingItsNetwork() async {
        let vault = RecordingVault()
        let store = OptInCredentialStore(vault: vault)
        let result = await store.perform(.remove(network), known: [], eligible: [], excluded: [network], consent: CredentialStorageConsent())
        #expect(result == .removed)
        #expect(await vault.requests == [.remove(network)])
    }

    @Test func keychainIdentityPreservesSSIDBytesAndSecurityWithoutDisplayNames() {
        let first = NetworkID(ssid: Data([0xff, 0, 65]), security: 4)
        let second = NetworkID(ssid: first.ssid, security: 13)
        let a = StoredCredentialIdentity.account(for: first)
        let b = StoredCredentialIdentity.account(for: second)
        #expect(a != b)
        #expect(StoredCredentialIdentity.network(for: a) == first)
        #expect(StoredCredentialIdentity.network(for: b) == second)
        for malformed in ["v2:4:QQ==", "v1:-1:QQ==", "v1:4:", "v1:4:???", "v1:4:QQ==:extra"] {
            #expect(StoredCredentialIdentity.network(for: malformed) == nil)
        }
    }

    @Test func revokedConsentPreventsAnInsertAndCompensatesOnlyNewCopies() {
        let revoked = CredentialStorageConsent()
        revoked.revoke()
        var inserts = 0
        var removals = 0
        let blocked = CredentialStorageCommit.perform(consent: revoked, insert: {
            inserts += 1; return .stored
        }, removeNewCopy: { removals += 1; return 0 })
        #expect(blocked == .cancelled && inserts == 0 && removals == 0)

        let duringWrite = CredentialStorageConsent()
        let compensated = CredentialStorageCommit.perform(consent: duringWrite, insert: {
            duringWrite.revoke(); return .stored
        }, removeNewCopy: { removals += 1; return 0 })
        #expect(compensated == .cancelled && removals == 1)

        let duplicate = CredentialStorageConsent()
        let preserved = CredentialStorageCommit.perform(consent: duplicate, insert: {
            duplicate.revoke(); return .alreadyStored
        }, removeNewCopy: { removals += 1; return 0 })
        #expect(preserved == .alreadyStored && removals == 1)
    }

    @Test func failedCompensationIsReportedForManualCleanup() {
        let consent = CredentialStorageConsent()
        let result = CredentialStorageCommit.perform(consent: consent, insert: {
            consent.revoke(); return .stored
        }, removeNewCopy: { -999 })
        #expect(result == .cleanupRequired(-999))
    }
}
