#if os(macOS)
import Foundation
import Observation
import SwitchNETCore

@MainActor @Observable
final class NetworkCredentialStorage {
    struct Record {
        let request: StoredCredentialRequest
        let result: StoredCredentialResult
    }

    private(set) var running = false
    private(set) var importing = false
    private(set) var cancellationRequested = false
    private(set) var storedNetworks: Set<NetworkID> = []
    /// Stored networks whose password macOS won't release until the user allows it again.
    private(set) var needingPermission: Set<NetworkID> = []
    private(set) var record: Record?
    private(set) var cleanupIssue: Record?
    @ObservationIgnored private let store: OptInCredentialStore
    @ObservationIgnored private var consent: CredentialStorageConsent?
    @ObservationIgnored private var generation = 0

    init(simulation: Bool, vault: (any NetworkCredentialVault)? = nil) {
        store = OptInCredentialStore(vault: simulation ? nil : vault ?? MacOSNetworkCredentialVault())
    }

    func run(_ request: StoredCredentialRequest, known: Set<NetworkID>, excluded: Set<NetworkID>) {
        guard !running else { return }
        running = true
        switch request {
        case .importFrom, .storeEntered: importing = true
        default: importing = false
        }
        cancellationRequested = false
        record = nil
        let token = generation
        let consent = CredentialStorageConsent()
        self.consent = consent
        Task {
            let result = await store.perform(request, known: known,
                                             eligible: Set(known.filter(AssociationScope.supports)),
                                             excluded: excluded, consent: consent)
            importing = false
            var refreshedNetworks: Set<NetworkID>?
            if case let .networks(networks) = result {
                storedNetworks = Set(networks)
                refreshedNetworks = storedNetworks
            } else {
                // Metadata only. Never re-read the original Wi-Fi credential or verify automatically.
                let refreshed = await store.perform(.list, known: [], eligible: [], excluded: [],
                                                     consent: CredentialStorageConsent())
                if case let .networks(networks) = refreshed {
                    storedNetworks = Set(networks)
                    refreshedNetworks = storedNetworks
                }
            }
            await readPermission()
            running = false
            cancellationRequested = false
            self.consent = nil
            if case .cleanupRequired = result {
                cleanupIssue = Record(request: request, result: result)
            } else if let cleanupIssue, let network = Self.target(of: cleanupIssue.request),
                      refreshedNetworks?.contains(network) == false {
                self.cleanupIssue = nil
            }
            if token == generation {
                record = Record(request: request, result: result)
            } else if case .cleanupRequired = result {
                // Do not hide a stored-copy cleanup failure when the user leaves the pane.
                record = Record(request: request, result: result)
            }
        }
    }

    /// Checks again without holding up the user's requests, since the keychain may have been locked or unlocked.
    func refreshPermission() async {
        guard !running else { return }
        await readPermission()
    }

    private func readPermission() async {
        let result = await store.perform(.needingPermission, known: [], eligible: [], excluded: [],
                                         consent: CredentialStorageConsent())
        if case let .networks(networks) = result { needingPermission = Set(networks) }
    }

    private static func target(of request: StoredCredentialRequest) -> NetworkID? {
        switch request {
        case let .importFrom(network, _), let .storeEntered(network, _, _): network
        default: nil
        }
    }

    func cancelImport() {
        consent?.revoke()
        cancellationRequested = running
    }

    func invalidate() {
        generation += 1
        consent?.revoke()
        if running && importing { cancellationRequested = true }
        record = nil
    }
}
#endif
