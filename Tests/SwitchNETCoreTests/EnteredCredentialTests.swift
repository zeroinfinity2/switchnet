import Foundation
import SwitchNETCore
import Testing

private actor ConsumingVault: NetworkCredentialVault {
    private(set) var consumed: [UInt8]?
    private(set) var requests = 0
    func perform(_ request: StoredCredentialRequest, consent: CredentialStorageConsent) -> StoredCredentialResult {
        requests += 1
        if case let .storeEntered(_, credential, _) = request { consumed = credential.consume() }
        return .stored
    }
}

@Suite struct EnteredCredentialTests {
    private let network = NetworkID(ssid: Data("Saved".utf8), security: 13)

    @Test func passphraseRules() {
        #expect(EnteredCredential.isValidPassphrase("correct horse"))
        #expect(!EnteredCredential.isValidPassphrase("short"))
        #expect(!EnteredCredential.isValidPassphrase(String(repeating: "a", count: 64) + "x"))
        #expect(EnteredCredential.isValidPassphrase(String(repeating: "0f", count: 32)))
        #expect(!EnteredCredential.isValidPassphrase(String(repeating: "zz", count: 32)))
        #expect(!EnteredCredential.isValidPassphrase("pässwörd123"))
    }

    @Test func consumesOnce() {
        let credential = EnteredCredential("password1")
        #expect(credential.consume() == Array("password1".utf8))
        #expect(credential.consume() == nil)
    }

    @Test func storeHandsPasswordToVaultOnceThenDiscards() async {
        let vault = ConsumingVault()
        let store = OptInCredentialStore(vault: vault)
        let credential = EnteredCredential("password1")
        let result = await store.perform(.storeEntered(network, credential), known: [network], eligible: [network],
                                         excluded: [], consent: CredentialStorageConsent())
        #expect(result == .stored)
        #expect(await vault.consumed == Array("password1".utf8))
        #expect(credential.consume() == nil)
    }

    @Test func rejectedRequestStillDiscardsPassword() async {
        let store = OptInCredentialStore(vault: ConsumingVault())
        let credential = EnteredCredential("password1")
        let result = await store.perform(.storeEntered(network, credential), known: [], eligible: [network],
                                         excluded: [], consent: CredentialStorageConsent())
        #expect(result == .unknownNetwork)
        #expect(credential.consume() == nil)
    }

    /// Changing a password is one request, so there is no moment without a saved copy.
    @Test func replacingIsOneRequestAndDiscardsPassword() async {
        let vault = ConsumingVault()
        let store = OptInCredentialStore(vault: vault)
        let credential = EnteredCredential("password2")
        let result = await store.perform(.storeEntered(network, credential, replacing: true), known: [network],
                                         eligible: [network], excluded: [], consent: CredentialStorageConsent())
        #expect(result == .stored)
        #expect(await vault.requests == 1)
        #expect(await vault.consumed == Array("password2".utf8))
        #expect(credential.consume() == nil)
    }

    @Test func excludedNetworkIsRejected() async {
        let store = OptInCredentialStore(vault: ConsumingVault())
        let result = await store.perform(.storeEntered(network, EnteredCredential("password1")), known: [network],
                                         eligible: [network], excluded: [network], consent: CredentialStorageConsent())
        #expect(result == .excluded)
    }
}
