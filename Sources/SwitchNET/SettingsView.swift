#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI
import SwitchNETCore

struct SettingsView: View {
    private enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case switching = "Switching"
        case networks = "Networks"
        case connectivity = "Connectivity"
        case advanced = "Advanced"

        var id: Self { self }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .switching: "arrow.left.arrow.right"
            case .networks: "wifi"
            case .connectivity: "globe"
            case .advanced: "slider.horizontal.3"
            }
        }
    }

    @Bindable var model: NetworkMonitor
    let showHistory: () -> Void
    let exportDiagnostics: () -> Void

    @State private var selection: Pane? = .general
    @AppStorage("developerMode") private var developerMode = false
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError: String?
    @State private var confirmingReset = false
    @State private var confirmingHistoryClear = false
    @State private var gatewayPort: UInt16 = 443
    @State private var endpointAddress = ""

    var body: some View {
        HStack(spacing: 0) {
            List(Pane.allCases, selection: $selection) { pane in
                Label(pane.rawValue, systemImage: pane.symbol)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Settings sections")
            .frame(width: 157)
            Divider()
            Form {
                switch selection ?? .general {
                case .general: general
                case .switching: switching
                case .networks: networks
                case .connectivity: connectivity
                case .advanced: advanced
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 555, idealWidth: 590, minHeight: 310, idealHeight: 350)
        .onAppear { refreshSystemSettings() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemSettings()
        }
    }

    @ViewBuilder private var general: some View {
        Section("General") {
            Picker("Switching mode", selection: $model.switchingMode) {
                ForEach(SwitchingMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(model.mock)
            Text(model.switchingMode.summary + (model.switchingMode == .monitorOnly ? "" : " At most \(AutomaticSwitching.maximumAttempts) automatic switches in 30 minutes; a failed switch rejoins the current network. You can pause from the menu bar."))
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle("Manual switching", isOn: $model.manualSwitchingEnabled)
                .toggleStyle(.switch)
                .disabled(model.mock)
            Text("Shows a Switch button in the menu bar when SwitchNET recommends a network. Save the password of each network you switch to under Networks › Passwords for switching, because macOS does not share its saved passwords with apps. Automatic switching also needs the current network's password.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Picker("Menu bar", selection: $model.menuText) {
                Text("Icon only").tag(NetworkMonitor.MenuText.icon)
                Text("Icon + signal").tag(NetworkMonitor.MenuText.rssi)
                Text("Icon + network name").tag(NetworkMonitor.MenuText.ssid)
            }
            Toggle("Launch at login", isOn: Binding(
                get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                set: { enabled in setLaunchAtLogin(enabled) }
            ))
            .toggleStyle(.switch)
            .disabled(model.mock)

            if model.mock {
                Text("Launch at login is available in live monitoring.")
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
            Toggle("Recommendation notifications", isOn: Binding(get: { notifications.enabled }, set: { enabled in
                notifications.setEnabled(enabled)
            }))
            .toggleStyle(.switch)
            .disabled(!notifications.available || notifications.requesting)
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
                Text("Allow SwitchNET in System Settings → Notifications to receive alerts.")
                    .foregroundStyle(.secondary)
            } else if model.mock {
                Text("Recommendation notifications are available in live monitoring.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var switching: some View {
        Section("Recommendations") {
            Picker("Optimization profile", selection: $model.policy.optimizationProfile) {
                ForEach(OptimizationProfile.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(profileEvidence)
                .font(.callout)
                .foregroundStyle(.secondary)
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

    private var profileEvidence: String {
        switch model.policy.optimizationProfile {
        case .balanced: "Combines PHY rate, gateway TCP timing and signal stability when available."
        case .bandwidth: "Uses observed PHY rates as evidence of Wi-Fi link performance."
        case .latency: "Uses previous gateway TCP checks on the same port."
        case .reliability: "Uses variation in previously observed signal-to-noise ratio."
        }
    }

    @ViewBuilder private var networks: some View {
        Section("Saved networks") {
            if model.savedProfiles.isEmpty {
                Text("Saved profiles appear after a successful scan.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.savedProfiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                    id: \.self) { network in
                networkSettings(for: network)
            }
        }
        NetworkCredentialStorageView(model: model)
        Section("Nearby Wi-Fi performance") {
            let candidates = model.nearbyAccessPoints.filter { !model.policy.excluded.contains($0.network) }
                .sorted { ($0.signal.rssi ?? -200) > ($1.signal.rssi ?? -200) }
            if candidates.isEmpty {
                Text("Estimates appear after a scan finds a saved alternative with recommendations enabled.")
                    .foregroundStyle(.secondary)
            } else {
                let profiles = model.history.snapshot.performanceProfiles ?? PerformanceProfiles()
                ForEach(Array(candidates.enumerated()), id: \.offset) { _, candidate in
                    PerformanceEstimateRow(candidate: candidate, profiles: profiles)
                }
            }
        }
    }

    private func networkSettings(for network: NetworkID) -> some View {
        let excluded = model.policy.excluded.contains(network)
        let preference = model.policy.preference(for: network)
        return DisclosureGroup {
            Toggle("Include in recommendations", isOn: Binding(
                get: { !model.policy.excluded.contains(network) },
                set: { included in
                    if included { model.policy.excluded.remove(network) }
                    else { model.policy.excluded.insert(network) }
                }
            ))
            .accessibilityLabel("Include \(network.name) in recommendations")
            Picker("Network use", selection: networkPreference(\.purpose, for: network)) {
                ForEach(NetworkPreference.Purpose.allCases) { Text($0.rawValue).tag($0) }
            }
            .help("Recommendations stay within the current network’s use, including after a brief disconnection.")
            Picker("Priority", selection: networkPreference(\.priority, for: network)) {
                ForEach(NetworkPreference.Priority.allCases) { Text($0.rawValue).tag($0) }
            }
            .help("Priority favors saved networks with comparable performance.")
        } label: {
            LabeledContent(network.name) {
                if excluded {
                    Text("Excluded").foregroundStyle(.secondary)
                } else {
                    Text("\(preference.purpose.rawValue) · \(preference.priority.rawValue)")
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

    @ViewBuilder private var connectivity: some View {
        Section("VPN") {
            LabeledContent("Status", value: model.vpnStatus.label)
            Picker("When active or uncertain", selection: $model.policy.vpnBehavior) {
                ForEach(VPNBehavior.allCases) { Text($0.rawValue).tag($0) }
            }
            Text("A tunnel interface can belong to a VPN or another system service. Detection may miss some VPNs.")
                .foregroundStyle(.secondary)
            Text("Pausing holds recommendations, alerts and connectivity checks while Wi-Fi monitoring continues.")
                .foregroundStyle(.secondary)
        }
        Section("Wi-Fi status") {
            LabeledContent("Route", value: model.path)
            LabeledContent("Local IP", value: model.localNetwork.label)
            if let explanation = model.localNetwork.explanation {
                Text(explanation).foregroundStyle(.secondary)
            }
            LabeledContent("Signal-to-noise ratio", value: model.link.signal.snr.map { "\($0) dB" } ?? "Unavailable")
            if !model.mock {
                LabeledContent("Location Services", value: model.authorized ? "Allowed" : "Permission needed")
                if !model.authorized {
                    Button(model.authorization == .notDetermined ? "Allow Wi-Fi Identification" : "Open Location Settings",
                           action: model.requestLocation)
                }
            }
        }
        Section("Wi-Fi gateway check") {
            Picker("TCP port", selection: $gatewayPort) {
                Text("443").tag(UInt16(443))
                Text("80").tag(UInt16(80))
            }
            .disabled(model.connectivity.running != nil)
            Button(model.connectivity.running == .gateway ? "Checking Gateway…" : "Check Gateway") {
                model.checkGateway(port: gatewayPort)
            }
            .disabled(!model.canCheckConnectivity)
            if let result = model.connectivity.gatewayResult {
                Text(result.summary).foregroundStyle(.secondary)
                if let guidance = result.guidance {
                    Text(guidance).foregroundStyle(.secondary)
                }
            }
        }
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
        automaticChecksSection
    }

    @ViewBuilder private var automaticChecksSection: some View {
        Section("Automatic checks") {
            Toggle("Check periodically", isOn: $model.automaticChecks.enabled)
                .toggleStyle(.switch)
            Picker("Interval", selection: $model.automaticChecks.intervalMinutes) {
                ForEach(AutomaticChecks.intervals, id: \.self) { Text("Every \($0) minutes").tag($0) }
            }
            .disabled(!model.automaticChecks.enabled)
            Picker("Gateway TCP port", selection: $model.automaticChecks.gatewayPort) {
                Text("443").tag(UInt16(443))
                Text("80").tag(UInt16(80))
            }
            .disabled(!model.automaticChecks.enabled)
            TextField("HTTPS endpoint (optional)", text: $model.automaticChecks.endpoint,
                      prompt: Text("https://example.com"))
                .disabled(!model.automaticChecks.enabled)
            if !model.automaticChecks.endpoint.isEmpty, model.automaticChecks.endpointURL == nil {
                Text("Enter an HTTPS URL without credentials, query parameters or a fragment. The endpoint check is skipped until then.")
                    .foregroundStyle(.secondary)
            }
            Text("Sends one gateway connection and, if set, one HEAD request per interval while Wi-Fi is connected. Checks wait 30 seconds after a network change and follow the VPN setting. Gateway timings feed the Latency profile. History records a check only when its outcome changes.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var advanced: some View {
        Section("Diagnostics") {
            if developerMode {
                Picker("System logging", selection: $model.logging) {
                    ForEach(NetworkMonitor.Logging.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Button("Export Diagnostics…", action: exportDiagnostics)
                .disabled(!model.history.isReady)
        }
        Section("Connection history") {
            LabeledContent("Retained measurements", value: model.history.snapshot.measurements.count.formatted())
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
                    Text("This deletes the retained signal measurements, events and network performance profiles.")
                }
        }
        Section("Monitoring") {
            Button("Restore Monitoring Defaults…") { confirmingReset = true }
                .confirmationDialog("Restore monitoring defaults?", isPresented: $confirmingReset, titleVisibility: .visible) {
                    Button("Restore Defaults", role: .destructive) {
                        model.policy = SwitchingPolicy()
                        model.menuText = .icon
                        model.automaticChecks = AutomaticChecks()
                    }
                } message: {
                    Text("This resets scan intervals, optimization settings, saved-network preferences, automatic checks and menu bar display.")
                }
        }
        Section("Developer") {
            Toggle("Developer mode", isOn: $developerMode)
                .toggleStyle(.switch)
            Text("Shows threshold tuning, system logging and the association, credential and simulation test tools.")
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
