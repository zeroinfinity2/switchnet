#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI
import SwitchNETCore

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case switching = "Switching"
    case passwords = "Passwords"
    case networks = "Networks"
    case connection = "Connection"
    case advanced = "Advanced"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .switching: "arrow.left.arrow.right"
        case .passwords: "key"
        case .networks: "wifi"
        case .connection: "globe"
        case .advanced: "slider.horizontal.3"
        }
    }
}

/// Lets the menu bar open Settings at the right place.
@MainActor @Observable
final class SettingsNavigation {
    var pane = SettingsPane.general
    /// A network whose password entry should open as soon as Passwords appears.
    var addPasswordFor: NetworkID?
}

struct SettingsView: View {
    @Bindable var model: NetworkMonitor
    @Bindable var navigation: SettingsNavigation
    let showHistory: () -> Void
    let exportDiagnostics: () -> Void

    @AppStorage("developerMode") private var developerMode = false
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError: String?
    @State private var confirmingReset = false
    @State private var confirmingHistoryClear = false
    @State private var gatewayPort: UInt16 = 443
    @State private var endpointAddress = ""

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsPane.allCases, selection: Binding(get: { navigation.pane },
                                                              set: { if let pane = $0 { navigation.pane = pane } })) { pane in
                Label(pane.rawValue, systemImage: pane.symbol)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Settings sections")
            .frame(width: 157)
            Divider()
            Form {
                switch navigation.pane {
                case .general: general
                case .passwords: NetworkCredentialStorageView(model: model, navigation: navigation)
                case .switching: switching
                case .networks: networks
                case .connection: connection
                case .advanced: advanced
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 580, idealWidth: 640, minHeight: 360, idealHeight: 500)
        .onAppear { refreshSystemSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemSettings()
        }
    }

    @ViewBuilder private var general: some View {
        Section("General") {
            Picker("Show in menu bar", selection: $model.menuText) {
                Text("Icon only").tag(NetworkMonitor.MenuText.icon)
                Text("Icon + signal").tag(NetworkMonitor.MenuText.rssi)
                Text("Icon + network name").tag(NetworkMonitor.MenuText.ssid)
            }
            Toggle("Open SwitchNET when you log in", isOn: Binding(
                get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                set: { enabled in setLaunchAtLogin(enabled) }
            ))
            .toggleStyle(.switch)
            .disabled(model.mock)

            if model.mock {
                Text("Not available in the demo.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if loginStatus == .requiresApproval {
                Button("Approve in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let loginError {
                Label(loginError, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        Section("Notifications") {
            let notifications = model.recommendationNotifications
            Toggle("Notify me about better networks and switches", isOn: Binding(get: { notifications.enabled }, set: { enabled in
                notifications.setEnabled(enabled)
            }))
            .toggleStyle(.switch)
            .disabled(!notifications.available || notifications.requesting)
            Text("At most one suggestion every 30 minutes.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button(notifications.sendingTest ? "Sending…" : "Send Test Notification") {
                notifications.sendTest()
            }
            .disabled(!notifications.available || notifications.requesting || notifications.sendingTest)
            if let status = notifications.testStatus {
                Text(status).foregroundStyle(.secondary)
            }
            if notifications.requestFailed {
                Text("Couldn’t request permission.")
                    .foregroundStyle(.secondary)
            }
            if notifications.enabled, notifications.permission == .undetermined, !notifications.requesting {
                Button("Allow Notifications…") { notifications.requestPermission() }
            } else if notifications.enabled, notifications.permission == .blocked {
                Text("Allow SwitchNET in System Settings › Notifications to receive alerts.")
                    .foregroundStyle(.secondary)
            } else if model.mock {
                Text("Not available in the demo.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var switching: some View {
        Section("When a better network is nearby") {
            Picker("When a better network is nearby", selection: $model.switchingMode) {
                ForEach(SwitchingMode.allCases) { mode in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.rawValue)
                        Text(mode.summary).font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .disabled(model.mock)
            if model.switchingMode != .monitorOnly, !model.mock, model.credentialStorage.storedNetworks.count < 2 {
                Label("SwitchNET can’t switch for you until at least two networks have saved passwords.",
                      systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            }
            if model.switchingMode != .monitorOnly {
                Text("SwitchNET switches at most \(AutomaticSwitching.maximumAttempts) times in 30 minutes, and goes back if a switch doesn’t work. You can pause it from the menu bar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        Section("Switching yourself") {
            Toggle("Show Switch buttons in the menu", isOn: $model.manualSwitchingEnabled)
                .toggleStyle(.switch)
                .disabled(model.mock)
        }
        Section("Passwords") {
            LabeledContent("Networks ready for switching", value: "\(model.credentialStorage.storedNetworks.count)")
            Button("Manage Passwords…") { navigation.pane = .passwords }
        }
        Section("What matters most to you") {
            Picker("Prefer", selection: $model.policy.optimizationProfile) {
                ForEach(OptimizationProfile.allCases) { Text($0.title).tag($0) }
            }
            Text(model.policy.optimizationProfile.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
            if model.policy.optimizationProfile == .latency, !model.automaticChecks.enabled {
                Text("SwitchNET needs regular connection checks to compare response times.")
                    .font(.callout)
                Button("Turn On Connection Checks") { model.automaticChecks.enabled = true }
            }
        }
        if developerMode {
            Section("Thresholds") {
                adjustment("Sample interval", $model.policy.sampleInterval, 2 ... 30, "s")
                adjustment("Base scan interval", $model.policy.scanInterval, 10 ... 120, "s")
                adjustment("Weak signal threshold", $model.policy.weakThreshold, -90 ... -45, "dBm")
                adjustment("Weak-link signal margin", $model.policy.minimumImprovement, 3 ... 30, "dB")
                adjustment("Candidate stability", $model.policy.stability, 5 ... 120, "s")
            }
        }
    }

    @ViewBuilder private var networks: some View {
        Section("Networks saved on this Mac") {
            if model.savedProfiles.isEmpty {
                Text("Your networks appear here once SwitchNET has looked for them.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.savedProfiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                    id: \.self) { network in
                networkSettings(for: network)
            }
        }
        Section("Nearby now") {
            let candidates = model.nearbyAccessPoints.filter { !model.policy.excluded.contains($0.network) }
                .sorted { ($0.signal.rssi ?? -200) > ($1.signal.rssi ?? -200) }
            if candidates.isEmpty {
                Text("None of your other networks are in range.")
                    .foregroundStyle(.secondary)
            } else {
                let profiles = model.history.snapshot.performanceProfiles ?? PerformanceProfiles()
                ForEach(Array(candidates.enumerated()), id: \.offset) { _, candidate in
                    PerformanceEstimateRow(candidate: candidate, profiles: profiles,
                                           weakThreshold: model.policy.weakThreshold, detailed: developerMode)
                }
            }
        }
    }

    private func networkSettings(for network: NetworkID) -> some View {
        let excluded = model.policy.excluded.contains(network)
        let preference = model.policy.preference(for: network)
        return DisclosureGroup {
            Toggle("Suggest and switch to this network", isOn: Binding(
                get: { !model.policy.excluded.contains(network) },
                set: { included in
                    if included { model.policy.excluded.remove(network) }
                    else { model.policy.excluded.insert(network) }
                }
            ))
            .accessibilityLabel("Suggest and switch to \(network.name)")
            Picker("Used for", selection: networkPreference(\.purpose, for: network)) {
                ForEach(NetworkPreference.Purpose.allCases) { Text($0.rawValue).tag($0) }
            }
            if preference.purpose == .localOnly {
                Text("For networks without internet, such as a camera or printer. SwitchNET won’t move you between these and your other networks.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Picker("Priority", selection: networkPreference(\.priority, for: network)) {
                ForEach(NetworkPreference.Priority.allCases) { Text($0.rawValue).tag($0) }
            }
            .help("Decides between networks that are about equally good.")
        } label: {
            LabeledContent(network.name) {
                if excluded {
                    Text("Excluded").foregroundStyle(.secondary)
                } else if preference != NetworkPreference() {
                    Text([preference.purpose == .localOnly ? preference.purpose.rawValue : nil,
                          preference.priority == .normal ? nil : "\(preference.priority.rawValue) priority"]
                        .compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func networkPreference<Value>(_ keyPath: WritableKeyPath<NetworkPreference, Value>,
                                          for network: NetworkID) -> Binding<Value> {
        Binding(get: {
            model.policy.preference(for: network)[keyPath: keyPath]
        }, set: { value in
            var preference = model.policy.preference(for: network)
            preference[keyPath: keyPath] = value
            model.policy.setPreference(preference, for: network)
        })
    }

    @ViewBuilder private var connection: some View {
        Section("Right now") {
            LabeledContent("Network", value: model.link.state == .connected ? model.link.network?.name ?? "Connected" : "Not connected")
            if model.link.state == .connected, let rssi = model.link.signal.rssi {
                LabeledContent("Signal", value: SignalQuality(rssi: rssi, weakThreshold: model.policy.weakThreshold).rawValue
                    + (developerMode ? " (\(rssi) dBm)" : ""))
            }
            LabeledContent("Status", value: developerMode ? model.localNetwork.label : model.localNetwork.title)
            if let explanation = model.localNetwork.explanation {
                Text(explanation).foregroundStyle(.secondary)
            }
            if developerMode {
                LabeledContent("Route", value: model.path)
                LabeledContent("Signal-to-noise ratio", value: model.link.signal.snr.map { "\($0) dB" } ?? "Unavailable")
            }
            if !model.mock, !model.authorized {
                LabeledContent("Location Services", value: "Needed to see network names")
                Button(model.authorization == .notDetermined ? "Allow Access…" : "Open Location Settings",
                       action: model.requestLocation)
            }
        }
        Section("Check your router") {
            Button(model.connectivity.running == .gateway ? "Checking…" : "Check Now") {
                model.checkGateway(port: gatewayPort)
            }
            .disabled(!model.canCheckConnectivity)
            if developerMode {
                Picker("TCP port", selection: $gatewayPort) {
                    Text("443").tag(UInt16(443))
                    Text("80").tag(UInt16(80))
                }
                .disabled(model.connectivity.running != nil)
            }
            if let result = model.connectivity.gatewayResult {
                Text(developerMode ? result.summary : result.plainSummary)
                if let guidance = result.guidance {
                    Text(guidance).foregroundStyle(.secondary)
                }
            }
        }
        automaticChecksSection
        Section("VPN") {
            LabeledContent("Status", value: model.vpnStatus.label)
            Picker("While a VPN is on", selection: $model.policy.vpnBehavior) {
                ForEach(VPNBehavior.allCases) { Text($0.title).tag($0) }
            }
            Text("SwitchNET never changes networks while a VPN is on. It can’t recognize every VPN.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        if developerMode { endpointSection }
    }

    @ViewBuilder private var endpointSection: some View {
        Section("HTTPS endpoint check") {
            TextField("Endpoint URL", text: $endpointAddress, prompt: Text("https://example.com"))
                .disabled(model.connectivity.running != nil)
                .onChange(of: endpointAddress) { model.connectivity.clearEndpointResult() }
            let endpoint = ConnectivityCheck.endpointURL(from: endpointAddress)
            if !endpointAddress.isEmpty, endpoint == nil {
                Text("Enter an HTTPS URL without credentials, query parameters or a fragment.")
                    .foregroundStyle(.secondary)
            }
            Button(model.connectivity.running == .httpsEndpoint ? "Checking Endpoint…" : "Check Endpoint") {
                if let endpoint { model.checkEndpoint(endpoint) }
            }
            .disabled(!model.canCheckConnectivity || endpoint == nil)
            Text(model.mock ? "Checks use simulated responses." : "Sends one HEAD request over the system route, which can use a VPN.")
                .foregroundStyle(.secondary)
            if let result = model.connectivity.endpointResult {
                Text(result.summary).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var automaticChecksSection: some View {
        Section("Regular checks") {
            Toggle("Check my connection regularly", isOn: $model.automaticChecks.enabled)
                .toggleStyle(.switch)
            if model.automaticChecks.enabled {
                Picker("How often", selection: $model.automaticChecks.intervalMinutes) {
                    ForEach(AutomaticChecks.intervals, id: \.self) { Text("Every \($0) minutes").tag($0) }
                }
            }
            // A website set earlier stays visible so it can be removed.
            if model.automaticChecks.enabled, developerMode || !model.automaticChecks.endpoint.isEmpty {
                TextField("Also check a website", text: $model.automaticChecks.endpoint, prompt: Text("https://example.com"))
                if !model.automaticChecks.endpoint.isEmpty, model.automaticChecks.endpointURL == nil {
                    Text("Enter an address that starts with https://, without a password or question mark. Until then, SwitchNET skips this check.")
                        .foregroundStyle(.secondary)
                }
            }
            if model.automaticChecks.enabled, developerMode {
                Picker("Gateway TCP port", selection: $model.automaticChecks.gatewayPort) {
                    Text("443").tag(UInt16(443))
                    Text("80").tag(UInt16(80))
                }
            }
            Text("Times how quickly your router responds, so SwitchNET can compare your networks.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var advanced: some View {
        Section("Help with a problem") {
            if developerMode {
                Picker("System logging", selection: $model.logging) {
                    ForEach(NetworkMonitor.Logging.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Button("Export Diagnostics…", action: exportDiagnostics)
                .disabled(!model.history.isReady)
            Text("Saves a file you can share when asking for help. It leaves out network names.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Section("Connection history") {
            if developerMode {
                LabeledContent("Retained measurements", value: model.history.snapshot.measurements.count.formatted())
            }
            Button("Open Connection History…", action: showHistory)
            Button("Clear Connection History…") { confirmingHistoryClear = true }
                .disabled(!model.history.isReady || (
                    model.history.snapshot.measurements.isEmpty && model.history.snapshot.events.isEmpty
                    && model.history.snapshot.performanceProfiles == nil
                    && model.history.storageError == nil
                ))
                .confirmationDialog("Clear connection history?", isPresented: $confirmingHistoryClear, titleVisibility: .visible) {
                    Button("Clear History", role: .destructive) {
                        Task { await model.history.clear() }
                    }
                } message: {
                    Text("This deletes your signal history, events and what SwitchNET has learned about each network’s speed. It can’t be undone.")
                }
        }
        Section("Start over") {
            Button("Reset Settings…") { confirmingReset = true }
                .confirmationDialog("Reset these settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
                    Button("Reset", role: .destructive) {
                        model.policy = SwitchingPolicy()
                        model.menuText = .icon
                        model.automaticChecks = AutomaticChecks()
                    }
                } message: {
                    Text("This resets what matters most to you, your choices for each network, connection checks, the VPN setting and what the menu bar shows. Your switching mode, passwords and history stay.")
                }
        }
        Section("Developer") {
            Toggle("Developer mode", isOn: $developerMode)
                .toggleStyle(.switch)
            Text("Shows signal measurements, fine-tuning and test tools.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        if developerMode {
            AssociationPreflightView(model: model)
            AssociationExperimentView(model: model)
            CredentialAccessView(model: model)
            SwitchingSimulationView()
        }
    }

    private func adjustment(_ label: String, _ binding: Binding<Double>, _ limits: ClosedRange<Double>, _ unit: String) -> some View {
        let value = "\(Int(binding.wrappedValue)) \(unit)"
        return LabeledContent(label) {
            HStack(spacing: 8) {
                Text(value).monospacedDigit()
                Stepper(label, value: binding, in: limits)
                    .labelsHidden()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: binding.wrappedValue = min(binding.wrappedValue + 1, limits.upperBound)
            case .decrement: binding.wrappedValue = max(binding.wrappedValue - 1, limits.lowerBound)
            @unknown default: break
            }
        }
    }

    private func refreshLoginStatus() {
        if !model.mock { loginStatus = SMAppService.mainApp.status }
    }

    private func refreshSystemSettings() {
        refreshLoginStatus()
        Task { await model.recommendationNotifications.refreshPermission() }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        guard !model.mock else { return }
        loginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = enabled ? "macOS couldn’t enable launch at login." : "macOS couldn’t disable launch at login."
        }
        refreshLoginStatus()
    }
}
#endif
