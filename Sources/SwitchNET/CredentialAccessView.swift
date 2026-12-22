#if os(macOS)
import SwiftUI
import SwitchNETCore

struct CredentialAccessView: View {
    let model: NetworkMonitor
    @State private var network: NetworkID?
    @State private var domain = CredentialDomain.user
    @State private var confirming = false

    private var check: CredentialAccessCheck { model.credentialAccess }

    var body: some View {
        Section("Saved credential access experiment") {
            Text("Test whether macOS allows SwitchNET to read an existing personal-network password. The password is discarded without being displayed or saved. Your Wi-Fi connection stays unchanged.")
                .foregroundStyle(.secondary)
            if model.mock {
                Text("Credential access is unavailable in simulation.").foregroundStyle(.secondary)
            } else {
                if networks.isEmpty {
                    Text("Saved personal-network profiles appear after a successful scan.")
                        .foregroundStyle(.secondary)
                }
                Picker("Saved network", selection: $network) {
                    Text("Choose a network").tag(Optional<NetworkID>.none)
                    ForEach(networks, id: \.self) { network in
                        Text(network.name).tag(Optional(network))
                    }
                }
                .disabled(check.running || confirming)
                Picker("Look up in", selection: $domain) {
                    ForEach(CredentialDomain.allCases) { Text($0.rawValue).tag($0) }
                }
                .disabled(check.running || confirming)
                Text(domain == .system
                     ? "macOS may require administrator authorization for each System keychain lookup."
                     : "The User keychain may have no entry even when the password exists in the System keychain.")
                    .font(.callout).foregroundStyle(.secondary)
                Button(check.running ? "Waiting for macOS…" : "Check Saved Credential Access…") { confirming = true }
                    .disabled(network == nil || check.running || model.credentialStorage.running || model.sleeping)
                    .confirmationDialog("Check saved credential access?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Check Access") {
                            guard let network, !model.sleeping else { return }
                            check.check(network: network, domain: domain, known: model.savedProfiles,
                                        excluded: model.policy.excluded)
                        }
                    } message: {
                        Text("Look up \(network?.name ?? "the selected network") in the \(domain.rawValue.lowercased()). macOS may ask for permission. SwitchNET will briefly read and discard the password, report the outcome, and leave your connection unchanged.")
                    }
                if check.running {
                    Text("Respond to any macOS authorization dialog. A lookup already in progress cannot be cancelled by SwitchNET.")
                        .foregroundStyle(.secondary)
                }
                if let observation = check.observation {
                    Text(summary(observation.outcome)).font(.callout)
                    Text("\(observation.network.name) · \(observation.domain.rawValue)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("This result does not verify association or enable switching. No other keychain domain was tried.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: network) { clear() }
        .onChange(of: domain) { clear() }
        .onChange(of: model.savedProfiles) { clear() }
        .onChange(of: model.policy) { clear() }
        .onChange(of: model.authorization) { clear() }
        .onChange(of: model.sleeping) { clear() }
        .onDisappear { clear() }
    }

    private var networks: [NetworkID] {
        model.savedProfiles.filter { MacOSSavedCredentialProbe.supports($0) && !model.policy.excluded.contains($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func clear() {
        confirming = false
        check.invalidate()
        if let network, !networks.contains(network) { self.network = nil }
    }

    private func summary(_ result: CredentialAccessResult) -> String {
        switch result {
        case .available: "Saved credential was readable and discarded."
        case .notFound: "No credential found in the selected keychain domain."
        case .denied: "macOS denied credential access."
        case .cancelled: "Credential access was cancelled."
        case .interactionUnavailable: "macOS could not request authorization in this context."
        case .noCredentialReturned: "The lookup succeeded but returned no credential."
        case .unknownNetwork: "The selected saved profile is no longer available."
        case .unsupportedNetwork: "This experiment supports WPA2, WPA/WPA2 and WPA2/WPA3 Personal networks only."
        case .profilesUnavailable: "Saved network profiles could not be read."
        case .excluded: "The selected network is excluded."
        case .unavailable: "Credential access is unavailable in this environment."
        case .busy: "Another credential lookup is still running."
        case let .failed(status): "Credential lookup failed with OSStatus \(status)."
        }
    }
}
#endif
