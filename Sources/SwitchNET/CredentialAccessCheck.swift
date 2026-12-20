#if os(macOS)
import Foundation
import Observation
import SwitchNETCore

@MainActor @Observable
final class CredentialAccessCheck {
    struct Record {
        let network: NetworkID
        let domain: CredentialDomain
        let outcome: CredentialAccessResult
    }

    private(set) var running = false
    private(set) var observation: Record?
    @ObservationIgnored private let access: SavedCredentialAccess
    @ObservationIgnored private var generation = 0

    init(simulation: Bool, probe: (any SavedCredentialProbe)? = nil) {
        access = SavedCredentialAccess(probe: simulation ? nil : probe ?? MacOSSavedCredentialProbe())
    }

    func check(network: NetworkID, domain: CredentialDomain, known: Set<NetworkID>, excluded: Set<NetworkID>) {
        guard !running else { return }
        running = true
        observation = nil
        let token = generation
        Task {
            let result = await access.check(network: network, domain: domain, known: known,
                                            eligible: Set(known.filter(MacOSSavedCredentialProbe.supports)),
                                            excluded: excluded)
            running = false
            guard token == generation else { return }
            observation = Record(network: network, domain: domain, outcome: result)
        }
    }

    func invalidate() {
        generation += 1
        observation = nil
        // A CoreWLAN keychain call already waiting for authorization cannot be cancelled here.
        // Keep the running guard until it returns, so another request cannot be started.
    }
}
#endif
