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
    @AppStorage("developerMode") private var developerMode = false
    private var storage: NetworkCredentialStorage { model.credentialStorage }

    var body: some View {
        Section("Passwords for switching") {
            Text("To switch to a network, SwitchNET needs its own copy of that network's password, because macOS doesn't share saved Wi-Fi passwords with apps. Save one for each network you want SwitchNET to move between. Copies are encrypted in your login Keychain, stay on this Mac and are used only to join that network.")
                .foregroundStyle(.secondary)
            if model.mock {
                Text("Keychain storage is unavailable in simulation.").foregroundStyle(.secondary)
            } else {
                Picker("Network", selection: $network) {
                    Text("Choose a network").tag(Optional<NetworkID>.none)
                    ForEach(networks, id: \.self) { network in
                        Text(storage.storedNetworks.contains(network) ? "\(network.name) · Password saved" : network.name)
                            .tag(Optional(network))
                    }
                }
                .disabled(storage.running || confirming)
                if let network {
                    let saved = storage.storedNetworks.contains(network)
                    LabeledContent("Password", value: saved ? "Saved for switching" : "Not saved")
                    if saved {
                        HStack {
                            Button("Check Password") { run(.verify(network)) }
                            Button("Remove Password…") { prepare(.remove(network)) }
                        }
                        .disabled(storage.running || model.sleeping)
                    } else {
                        Button("Enter Password…") { enteredText = ""; clipboardNote = nil; entering = true }
                            .disabled(storage.running || model.sleeping || !eligible.contains(network))
                        LabeledContent("Or import from") {
                            HStack {
                                Picker("Keychain", selection: $domain) {
                                    ForEach(CredentialDomain.allCases) { Text($0.rawValue).tag($0) }
                                }
                                .labelsHidden()
                                .fixedSize()
                                Button("Import…") { prepare(.importFrom(network, domain)) }
                            }
                        }
                        .disabled(storage.running || confirming || model.credentialAccess.running || model.sleeping
                                  || !eligible.contains(network))
                    }
                }
                if developerMode {
                    Button("Refresh Saved Passwords") { run(.list) }
                        .disabled(storage.running || model.sleeping)
                }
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
                Text("Enter Password… is the quickest way: in System Settings › Wi-Fi, choose Copy Password for the network, confirm with Touch ID, then paste it. Import reads the password macOS saved instead, and may ask for your Mac's administrator password once. Only WPA2, WPA/WPA2 and WPA2/WPA3 Personal networks are listed.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(pendingIsRemoval ? "Remove the saved password?" : "Import the password?",
                            isPresented: $confirming, titleVisibility: .visible,
                            presenting: pending) { request in
            switch request {
            case .remove:
                Button("Remove Password", role: .destructive) { run(request) }
            default:
                Button("Import") { run(request) }
            }
        } message: { request in
            switch request {
            case let .importFrom(network, domain):
                Text("SwitchNET reads the password for \(network.name) from the \(domain.rawValue.lowercased()) and saves an encrypted copy for switching. macOS may ask for your administrator password; SwitchNET never stores it. Your Wi-Fi connection doesn't change.")
            case let .remove(network):
                Text("SwitchNET will no longer be able to switch to \(network.name). The network and its password stay saved in macOS.")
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
            Text("In System Settings › Wi-Fi, click … next to the network, choose Copy Password and confirm with Touch ID. Paste it here. SwitchNET saves it encrypted in your login Keychain and clears the clipboard afterwards.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Wi-Fi password", text: $enteredText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveEntered)
            if !enteredText.isEmpty, !EnteredCredential.isValidPassphrase(enteredText) {
                Text("Wi-Fi passwords are 8–63 characters, or 64 hexadecimal digits.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("SwitchNET can't check the password until it switches. A wrong password shows up as a failed switch, and your Mac then goes back to your current network.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { enteredText = ""; entering = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save Password", action: saveEntered)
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
        case let .networks(networks): "\(networks.count) saved \(networks.count == 1 ? "password" : "passwords") found."
        case .stored: "Password saved. SwitchNET can now switch to this network."
        case .alreadyStored: "A password is already saved. Remove it first to save a changed one."
        case .readable: "The saved password can be read. It's checked for real the next time SwitchNET switches."
        case .removed: "Password removed."
        case .absent: "No saved password found."
        case .invalidPassword: "That isn't a valid Wi-Fi password. Nothing was stored."
        case .unknownNetwork: "The saved Wi-Fi profile is no longer available."
        case .unsupportedNetwork: "SwitchNET can't switch to this network's security type yet, so its password isn't saved."
        case .excluded: "This network is excluded."
        case .unavailable: "Keychain storage is unavailable in this environment."
        case .busy: "Another Keychain operation is still running."
        case .cancelled: "Import cancelled."
        case let .storageFailure(status): "The Keychain couldn't save or read the password (OSStatus \(status))."
        case let .cleanupRequired(status): "Import was cancelled but its saved password couldn't be removed (OSStatus \(status)). Remove it manually."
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
