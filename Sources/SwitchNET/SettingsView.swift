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
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError: String?
    @State private var confirmingReset = false
    @State private var confirmingHistoryClear = false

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
        .onAppear { refreshLoginStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
        }
    }

    private var general: some View {
        Section("General") {
            LabeledContent("Default mode", value: "Monitor Only")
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
    }

    private var switching: some View {
        Section("Recommendation thresholds") {
            adjustment("Sample interval", $model.policy.sampleInterval, 2 ... 30, "s")
            adjustment("Base scan interval", $model.policy.scanInterval, 10 ... 120, "s")
            adjustment("Weak signal threshold", $model.policy.weakThreshold, -90 ... -45, "dBm")
            adjustment("Minimum improvement", $model.policy.minimumImprovement, 3 ... 30, "dB")
            adjustment("Candidate stability", $model.policy.stability, 5 ... 120, "s")
        }
    }

    private var networks: some View {
        Section("Include in recommendations") {
            if model.savedProfiles.isEmpty {
                Text("Saved profiles appear after a successful scan.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.savedProfiles.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                    id: \.self) { network in
                Toggle(network.name, isOn: Binding(
                    get: { !model.policy.excluded.contains(network) },
                    set: { included in
                        if included { model.policy.excluded.remove(network) }
                        else { model.policy.excluded.insert(network) }
                    }
                ))
                .accessibilityLabel("Recommend \(network.name)")
            }
        }
    }

    private var connectivity: some View {
        Section("Wi-Fi status") {
            LabeledContent("Route", value: model.path)
            LabeledContent("Signal-to-noise ratio", value: model.link.signal.snr.map { "\($0) dB" } ?? "Unavailable")
            if !model.mock {
                LabeledContent("Location Services", value: model.authorized ? "Allowed" : "Permission needed")
                if !model.authorized {
                    Button(model.authorization == .notDetermined ? "Allow Wi-Fi Identification" : "Open Location Settings",
                           action: model.requestLocation)
                }
            }
        }
    }

    @ViewBuilder private var advanced: some View {
        Section("Diagnostics") {
            Picker("System logging", selection: $model.logging) {
                ForEach(NetworkMonitor.Logging.allCases) { Text($0.rawValue).tag($0) }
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
                    && model.history.storageError == nil
                ))
                .confirmationDialog("Clear connection history?", isPresented: $confirmingHistoryClear, titleVisibility: .visible) {
                    Button("Clear History", role: .destructive) {
                        Task { await model.history.clear() }
                    }
                } message: {
                    Text("This deletes the retained signal measurements and events.")
                }
        }
        Section("Monitoring") {
            Button("Restore Monitoring Defaults…") { confirmingReset = true }
                .confirmationDialog("Restore monitoring defaults?", isPresented: $confirmingReset, titleVisibility: .visible) {
                    Button("Restore Defaults", role: .destructive) {
                        model.policy = SwitchingPolicy()
                        model.menuText = .icon
                    }
                } message: {
                    Text("This resets scan intervals, recommendation thresholds, network exclusions and menu bar display.")
                }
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
