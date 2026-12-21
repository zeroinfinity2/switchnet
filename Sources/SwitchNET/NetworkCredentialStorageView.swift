#if os(macOS)
import AppKit
import SwiftUI
import SwitchNETCore

struct NetworkCredentialStorageView: View {
    let model: NetworkMonitor
    @State private var network: NetworkID?
    @State private var domain = CredentialDomain.system
    @State private var pending: StoredCredentialRequest?
    @State private var confirming = false
    @State private var entering = false
    @State private var enteredText = ""
    @State private var clipboardNote: String?
    private var storage: NetworkCredentialStorage { model.credentialStorage }

    var body: some View {
        Section("Per-network credential storage") {
            Text("Opt in for each network by importing its password into a separate SwitchNET entry in your default user Keychain, normally login. The encrypted copy stays until you remove it. It is not synced to iCloud.")
                .foregroundStyle(.secondary)
            if model.mock {
                Text("Keychain storage is unavailable in simulation.").foregroundStyle(.secondary)
            } else {
                Picker("Network", selection: $network) {
                    Text("Choose a network").tag(Optional<NetworkID>.none)
                    ForEach(networks, id: \.self) { network in
                        Text("\(network.name) · \(MacOSSavedCredentialProbe.securityLabel(network))").tag(Optional(network))
                    }
                }
                .disabled(storage.running || confirming)
                if let network {
                    LabeledContent("SwitchNET copy", value: storage.storedNetworks.contains(network) ? "Stored" : "Not stored")
                    Picker("Import from", selection: $domain) {
                        ForEach(CredentialDomain.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .disabled(storage.running || confirming)
                    Button("Import Saved Password…") { prepare(.importFrom(network, domain)) }
                        .disabled(storage.running || model.credentialAccess.running || model.sleeping || !eligible.contains(network)
                                  || storage.storedNetworks.contains(network))
                    Button("Enter Password…") { enteredText = ""; clipboardNote = nil; entering = true }
                        .disabled(storage.running || model.sleeping || !eligible.contains(network)
                                  || storage.storedNetworks.contains(network))
                    HStack {
                        Button("Verify Stored Access") { run(.verify(network)) }
                        Button("Remove SwitchNET Copy…") { prepare(.remove(network)) }
                    }
                    .disabled(storage.running || model.sleeping || !storage.storedNetworks.contains(network))
                }
                Button("Refresh Stored Networks") { run(.list) }
                    .disabled(storage.running || model.sleeping)
                if storage.running {
                    Text(storage.cancellationRequested ? "Cancellation requested. Finish any macOS dialog to continue." : "Working with Keychain… Respond to any macOS authorization dialog.")
                        .foregroundStyle(.secondary)
                    if storage.importing {
                        Button("Cancel Pending Import") { storage.cancelImport() }
                            .disabled(storage.cancellationRequested)
                    }
                }
                if let record = storage.record {
                    Text(message(record.result)).font(.callout)
                }
                if let clipboardNote {
                    Text(clipboardNote).font(.callout).foregroundStyle(.secondary)
                }
                if let issue = storage.cleanupIssue, issue.result != storage.record?.result {
                    Label(message(issue.result), systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
                Text("Import may require administrator authorization once for this copy. Verify reads only the SwitchNET entry. Enter Password… avoids that dialog: copy the password from System Settings › Wi-Fi with Touch ID, then paste it. Keychain locks or a changed app signature may still prompt.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(pendingIsRemoval ? "Remove the SwitchNET copy?" : "Save a SwitchNET copy?",
                            isPresented: $confirming, titleVisibility: .visible,
                            presenting: pending) { request in
            switch request {
            case .remove:
                Button("Remove Copy", role: .destructive) { run(request) }
            default:
                Button("Import and Store") { run(request) }
            }
        } message: { request in
            switch request {
            case let .importFrom(network, domain):
                Text("Import \(network.name) from the \(domain.rawValue.lowercased()) and keep an encrypted copy for SwitchNET in your default user Keychain. macOS may request authorization. Your administrator password is never stored. Your Wi-Fi connection stays unchanged.")
            case let .remove(network):
                Text("Remove SwitchNET’s stored password for \(network.name)? The original macOS Wi-Fi password and saved network remain unchanged.")
            default: Text("Your Wi-Fi connection stays unchanged.")
            }
        }
        .sheet(isPresented: $entering) { entrySheet }
        .onAppear { if !model.mock { run(.list) } }
        .onChange(of: network) { clear() }
        .onChange(of: domain) { clear() }
        .onChange(of: model.policy) { clear() }
        .onChange(of: model.authorization) { clear() }
        .onChange(of: model.sleeping) { clear() }
        .onDisappear { clear() }
    }

    private var entrySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enter the password for \(network?.name ?? "this network")").font(.headline)
            Text("In System Settings › Wi-Fi, click … next to the network, choose Copy Password and confirm with Touch ID. Paste it here. SwitchNET stores it as an encrypted copy in your login Keychain and clears the clipboard afterwards.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Wi-Fi password", text: $enteredText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveEntered)
            if !enteredText.isEmpty, !EnteredCredential.isValidPassphrase(enteredText) {
                Text("Wi-Fi passwords are 8–63 characters, or 64 hexadecimal digits.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("SwitchNET can't check the password until it switches. A wrong password shows up as a failed switch, and SwitchNET then rejoins your current network.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { enteredText = ""; entering = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save Copy", action: saveEntered)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!EnteredCredential.isValidPassphrase(enteredText))
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func saveEntered() {
        guard let network, EnteredCredential.isValidPassphrase(enteredText) else { return }
        let text = enteredText
        enteredText = ""
        entering = false
        run(.storeEntered(network, EnteredCredential(text)))
        // Clear the clipboard only if it still holds this password, so unrelated contents survive.
        let pasteboard = NSPasteboard.general
        if pasteboard.string(forType: .string) == text {
            pasteboard.clearContents()
            clipboardNote = "Clipboard cleared."
        }
    }

    private var eligible: Set<NetworkID> {
        Set(model.savedProfiles.filter { MacOSSavedCredentialProbe.supports($0) && !model.policy.excluded.contains($0) })
    }

    private var pendingIsRemoval: Bool {
        if let pending, case .remove = pending { return true }
        return false
    }

    private var networks: [NetworkID] {
        eligible.union(storage.storedNetworks)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func prepare(_ request: StoredCredentialRequest) { pending = request; confirming = true }
    private func run(_ request: StoredCredentialRequest) {
        guard !model.mock, !model.sleeping else { return }
        storage.run(request, known: model.savedProfiles, excluded: model.policy.excluded)
    }
    private func clear() { confirming = false; pending = nil; storage.invalidate() }

    private func message(_ result: StoredCredentialResult) -> String {
        switch result {
        case let .networks(networks): "\(networks.count) SwitchNET copies found."
        case .stored: "Opted in. An encrypted SwitchNET copy was stored."
        case .alreadyStored: "A copy already exists. Remove it before importing a changed password."
        case .readable: "Stored copy is readable. No original Wi-Fi credential lookup was made."
        case .removed: "SwitchNET copy removed."
        case .absent: "No SwitchNET copy found."
        case .invalidPassword: "That isn't a valid Wi-Fi password. Nothing was stored."
        case .unknownNetwork: "The saved Wi-Fi profile is no longer available."
        case .unsupportedNetwork: "Only saved personal-network passwords can be imported."
        case .excluded: "This network is excluded."
        case .unavailable: "Keychain storage is unavailable in this environment."
        case .busy: "Another Keychain operation is still running."
        case .cancelled: "Import cancelled."
        case let .storageFailure(status): "SwitchNET Keychain operation failed with OSStatus \(status)."
        case let .cleanupRequired(status): "Import was cancelled but its new copy could not be removed (OSStatus \(status)). Remove the SwitchNET copy manually."
        case let .sourceFailure(result): sourceMessage(result)
        }
    }

    private func sourceMessage(_ result: CredentialAccessResult) -> String {
        switch result {
        case .notFound: "No password found in the selected source keychain."
        case .denied: "macOS denied access to the original password."
        case .cancelled: "macOS authorization was cancelled."
        case .interactionUnavailable: "macOS could not request authorization in this context."
        case .profilesUnavailable: "Saved Wi-Fi profiles could not be read."
        case .noCredentialReturned: "The source lookup returned no password."
        case let .failed(status): "Source lookup failed with OSStatus \(status)."
        default: "The original password could not be imported."
        }
    }
}
#endif
