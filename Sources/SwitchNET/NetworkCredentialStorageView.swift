#if os(macOS)
import AppKit
import SwiftUI
import SwitchNETCore

struct NetworkCredentialStorageView: View {
    let model: NetworkMonitor
    @Bindable var navigation: SettingsNavigation
    /// The network whose password is being entered.
    @State private var network: NetworkID?
    @State private var showingText = false
    @State private var pending: StoredCredentialRequest?
    @State private var confirming = false
    @State private var entering = false
    @State private var enteredText = ""
    @State private var clipboardNote: String?
    @AppStorage("developerMode") private var developerMode = false
    private var storage: NetworkCredentialStorage { model.credentialStorage }

    var body: some View {
        Section("Passwords") {
            Text("SwitchNET needs a network’s password before it can switch to it. macOS doesn’t share the ones it has saved, so add each one here once.")
            Label("Encrypted in your Keychain. They never leave this Mac.", systemImage: "lock.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        if storage.running || feedback != nil || clipboardNote != nil || cleanupMessage != nil {
            Section { status }
        }
        if !storage.needingPermission.isEmpty {
            Section {
                Label("macOS needs your OK before SwitchNET can use some saved passwords. This usually happens after an update. Click Allow…, then choose Always Allow.",
                      systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            }
        }
        Section("Your networks") {
            if model.mock {
                Text("Not available in the demo.").foregroundStyle(.secondary)
            } else if networks.isEmpty {
                Text("Your networks appear here once SwitchNET has looked for them.").foregroundStyle(.secondary)
            }
            if !model.mock {
                ForEach(networks, id: \.self) { row(for: $0) }
            }
            if developerMode, !model.mock {
                Button("Refresh Saved Passwords") { run(.list) }
                    .disabled(storage.running || model.sleeping)
            }
        }
        Section {
            Text("Don’t see a network? Connect to it once in macOS first. If it’s still missing, SwitchNET can’t switch to it yet: that’s the case for networks without a password, networks that only allow WPA3, and work or school networks that ask for a user name.")
                .font(.callout)
                .foregroundStyle(.secondary)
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
                Text("SwitchNET copies the password for \(network.name) from \(domain == .system ? "this Mac" : "your user keychain"). macOS may ask for the password you use to log in or an administrator’s; SwitchNET never sees it.")
            case let .remove(network):
                Text("SwitchNET won’t be able to switch to \(network.name) until you add it again. Your Mac still remembers the network.")
            default: Text("Your Wi-Fi connection stays unchanged.")
            }
        }
        .sheet(isPresented: $entering) { entrySheet }
        .onAppear {
            if !model.mock { run(.list) }
            openRequestedEntry()
        }
        .onChange(of: navigation.addPasswordFor) { openRequestedEntry() }
        .onChange(of: model.policy) { clear() }
        .onChange(of: model.authorization) { clear() }
        .onChange(of: model.sleeping) { clear() }
        .onDisappear { clear() }
    }

    private func row(for network: NetworkID) -> some View {
        let saved = storage.storedNetworks.contains(network)
        let blocked = storage.running || confirming || model.sleeping
        return LabeledContent {
            HStack(spacing: 8) {
                if storage.needingPermission.contains(network) {
                    Button("Allow…") { run(.verify(network)) }
                        .accessibilityLabel("Allow SwitchNET to use the password for \(network.name)")
                        .disabled(blocked)
                } else if saved {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else {
                    Button("Add Password…") { enter(network) }
                        .accessibilityLabel("Add password for \(network.name)")
                        .disabled(blocked)
                }
                Menu {
                    if saved {
                        Button("Change Password…") { enter(network) }
                        Button("Check Saved Password") { run(.verify(network)) }
                        Button("Remove Password…") { prepare(.remove(network)) }
                    } else {
                        Button("Import from This Mac…") { prepare(.importFrom(network, .system)) }
                        // macOS keeps Wi-Fi passwords in the System keychain; the other one is rarely useful.
                        if developerMode {
                            Button("Import from User Keychain…") { prepare(.importFrom(network, .user)) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("More options for \(network.name)")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(blocked)
            }
        } label: {
            Text(network.name)
            if network == model.link.network { Text("Connected now") }
        }
    }

    @ViewBuilder private var status: some View {
        if storage.running {
            HStack {
                ProgressView().controlSize(.small)
                Text(storage.cancellationRequested ? "Cancelling. Close any macOS message to continue."
                    : "Working… If macOS asks for permission, answer to continue.")
            }
            if storage.importing {
                Button("Cancel") { storage.cancelImport() }
                    .disabled(storage.cancellationRequested)
            }
        }
        if let feedback { Text(feedback) }
        if let clipboardNote { Text(clipboardNote).font(.callout).foregroundStyle(.secondary) }
        if let cleanupMessage {
            Label(cleanupMessage, systemImage: "exclamationmark.triangle")
        }
    }

    /// The last result with its network's name. The routine list on opening isn't news.
    private var feedback: String? {
        guard let record = storage.record else { return nil }
        let network: NetworkID? = switch record.request {
        case .list, .needingPermission: nil
        case let .importFrom(network, _), let .storeEntered(network, _, _), let .verify(network), let .remove(network): network
        }
        guard let network else {
            if case .networks = record.result, !developerMode { return nil }
            return message(record.result)
        }
        return "\(network.name): \(message(record.result))"
    }

    private var cleanupMessage: String? {
        guard let issue = storage.cleanupIssue, issue.result != storage.record?.result else { return nil }
        return message(issue.result)
    }

    private func enter(_ network: NetworkID) {
        clear()
        self.network = network
        enteredText = ""
        clipboardNote = nil
        showingText = false
        entering = true
    }

    /// Opens entry for the network chosen in the menu bar.
    private func openRequestedEntry() {
        guard let requested = navigation.addPasswordFor else { return }
        navigation.addPasswordFor = nil
        guard !model.mock, eligible.contains(requested) else { return }
        enter(requested)
    }

    private var entrySheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Password for \(network?.name ?? "this network")").font(.headline)
            Text("Type it, or copy it from your Mac:")
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Open Wi-Fi Settings.")
                Text("2. Click the … button next to the network and choose Copy Password.")
                Text("3. Come back here and paste it.")
            }
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Button("Open Wi-Fi Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!)
            }
            Group {
                if showingText {
                    TextField("Wi-Fi password", text: $enteredText)
                } else {
                    SecureField("Wi-Fi password", text: $enteredText)
                }
            }
            .textFieldStyle(.roundedBorder)
            .onSubmit(saveEntered)
            Toggle("Show password", isOn: $showingText)
                .toggleStyle(.checkbox)
            if !enteredText.isEmpty, !EnteredCredential.isValidPassphrase(enteredText) {
                Text("Wi-Fi passwords have at least 8 characters.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("SwitchNET finds out whether it’s right the first time it switches. If it’s wrong, your Mac goes back to the network you were on.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { enteredText = ""; entering = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save Password", action: saveEntered)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!EnteredCredential.isValidPassphrase(enteredText) || storage.running)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func saveEntered() {
        // A request made while another runs is dropped, which would lose the password.
        guard !storage.running, let network, EnteredCredential.isValidPassphrase(enteredText) else { return }
        let text = enteredText
        enteredText = ""
        entering = false
        run(.storeEntered(network, EnteredCredential(text), replacing: storage.storedNetworks.contains(network)))
        // Clear the clipboard only if it still holds this password, so unrelated contents survive.
        let pasteboard = NSPasteboard.general
        if pasteboard.string(forType: .string) == text {
            pasteboard.clearContents()
            clipboardNote = "The copied password was cleared from your clipboard."
        }
    }

    private var eligible: Set<NetworkID> {
        Set(model.savedProfiles.filter { AssociationScope.supports($0) && !model.policy.excluded.contains($0) })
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
        case .alreadyStored: "A password is already saved. Choose Change Password to replace it."
        case .readable: "SwitchNET can read the saved password. Whether it’s right shows the next time SwitchNET switches."
        case .removed: "Password removed."
        case .absent: "No saved password found."
        case .invalidPassword: "That can’t be a Wi-Fi password, so it wasn’t saved."
        case .unknownNetwork: "Your Mac no longer has this network saved."
        case .unsupportedNetwork: "SwitchNET can’t switch to this type of network yet, so the password wasn’t saved."
        case .excluded: "You excluded this network in Settings › Networks."
        case .unavailable: "Passwords can’t be saved right now."
        case .busy: "Still working on the last request."
        case .cancelled: "Cancelled. Nothing was saved."
        case let .storageFailure(status): "Your Keychain couldn’t save or read the password. Try again. (Error \(status))"
        case let .cleanupRequired(status): "You cancelled, but the password was already saved and couldn’t be removed. Remove it below. (Error \(status))"
        case let .sourceFailure(result): sourceMessage(result)
        }
    }

    private func sourceMessage(_ result: CredentialAccessResult) -> String {
        switch result {
        case .notFound: "macOS has no password to import for this network. Add it yourself instead."
        case .denied: "macOS didn’t allow it. Add the password yourself instead."
        case .cancelled: "Cancelled. Nothing was saved."
        case .interactionUnavailable: "macOS couldn’t ask for permission. Try again."
        case .profilesUnavailable: "SwitchNET couldn’t read this Mac’s saved networks."
        case .noCredentialReturned: "macOS has no password to import for this network. Add it yourself instead."
        case let .failed(status): "The import didn’t work. Add the password yourself instead. (Error \(status))"
        }
    }
}
#endif
