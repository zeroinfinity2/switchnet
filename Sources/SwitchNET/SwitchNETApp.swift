#if os(macOS)
import AppKit
import Charts
import SwiftUI
import SwitchNETCore

@main
struct SwitchNETApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let controller = MenuBarController()
        app.delegate = controller
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(controller) {}
    }
}

@MainActor
final class MenuBarController: NSObject, NSApplicationDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var settings: NSWindow?
    private var history: NSWindow?
    private let model: NetworkMonitor

    override init() {
        let args = ProcessInfo.processInfo.arguments
        let scenario = args.first(where: { $0.hasPrefix("--scenario=") })
            .flatMap { MockWiFiProvider.Scenario(rawValue: String($0.dropFirst("--scenario=".count))) }
        model = NetworkMonitor(scenario: args.contains("--mock") ? scenario ?? .stronger : nil)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = status.button {
            button.target = self
            button.action = #selector(togglePopover)
        }
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MonitorView(
            model: model, settings: { [weak self] in self?.showSettings() },
            history: { [weak self] in self?.showHistory() }
        ))
        model.onStatusChange = { [weak self] in self?.updateStatus() }
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        updateStatus()
        model.start()
    }

    @objc private func sleep() { model.setSleeping(true) }
    @objc private func wake() { model.setSleeping(false) }

    @objc private func togglePopover() {
        guard let button = status.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateStatus() {
        guard let button = status.button else { return }
        button.image = NSImage(systemSymbolName: model.stateIcon, accessibilityDescription: "SwitchNET")
        button.imagePosition = .imageLeading
        button.title = switch model.menuText {
        case .icon: ""
        case .rssi: model.link.signal.rssi.map { " \($0) dBm" } ?? ""
        case .ssid: model.link.network.map { " \(String($0.name.prefix(24)))" } ?? ""
        }
        button.toolTip = model.decision.explanation
    }

    private func showSettings() {
        if settings == nil { settings = window("SwitchNET Settings", SettingsView(model: model)) }
        show(settings)
    }

    private func showHistory() {
        if history == nil { history = window("Connection History", HistoryView(model: model)) }
        show(history)
    }

    private func window(_ title: String, _ content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func show(_ window: NSWindow?) {
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct MonitorView: View {
    let model: NetworkMonitor
    let settings: () -> Void
    let history: () -> Void

    private var networkName: String {
        switch model.link.state {
        case .unavailable: "Wi-Fi unavailable"
        case .disabled: "Wi-Fi is off"
        case .disconnected: "Disconnected"
        case .connected: model.link.network?.name ?? "Wi-Fi connected"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(model.mock ? "Simulation" : "Monitor Only", systemImage: model.stateIcon)
                    .font(.subheadline)
                Spacer()
                Button(model.scanning ? "Scanning…" : "Scan Now", action: model.scanNow)
                    .disabled(model.scanning || model.sleeping || !model.authorized || model.link.state == .disabled)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text(networkName).font(.headline)
                        Spacer()
                        Text(model.link.signal.rssi.map { "\($0) dBm" } ?? "—").monospacedDigit()
                    }
                    if let rssi = model.link.signal.rssi {
                        Gauge(value: Double(min(-35, max(-95, rssi))), in: -95 ... -35) {
                            Text("Signal strength")
                        }
                        .gaugeStyle(.linearCapacity)
                        .accessibilityValue("\(rssi) dBm")
                    }
                    Text(linkDetails).font(.caption).foregroundStyle(.secondary)
                    Text(model.path).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.authorized {
                Text("Allow Location Services to identify Wi-Fi networks on this Mac.")
                    .font(.callout)
                Button(model.authorization == .notDetermined ? "Allow Wi-Fi Identification" : "Open Location Settings",
                       action: model.requestLocation)
            }
            Text("Nearby Saved Networks").font(.headline)
            if model.known.isEmpty {
                Text(model.scanError ?? "No saved alternatives to display.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(model.known, id: \.network) { item in
                            HStack {
                                Text(item.network.name)
                                Spacer()
                                Text(item.signal.rssi.map { "\($0) dBm" } ?? "—").monospacedDigit()
                            }
                        }
                    }
                }
                .frame(height: min(96, CGFloat(model.known.count) * 23))
            }
            Divider()
            Text(model.decision.explanation).font(.callout)
            HStack {
                Button("Settings…", action: settings)
                Button("History…", action: history)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 345)
    }

    private var linkDetails: String {
        [model.link.signal.band, model.link.signal.channel.map { "Channel \($0)" },
         model.link.rate.map { "\(Int($0)) Mbps" }].compactMap { $0 }.joined(separator: "  ·  ")
    }
}

private struct SettingsView: View {
    @Bindable var model: NetworkMonitor

    var body: some View {
        TabView {
            Form {
                LabeledContent("Mode", value: "Monitor Only")
                Picker("Menu bar", selection: $model.menuText) {
                    ForEach(NetworkMonitor.MenuText.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gear") }

            Form {
                adjustment("Sample interval", $model.policy.sampleInterval, 2 ... 30, "s")
                adjustment("Base scan interval", $model.policy.scanInterval, 10 ... 120, "s")
                adjustment("Minimum improvement", $model.policy.minimumImprovement, 3 ... 30, "dB")
                adjustment("Weak signal threshold", $model.policy.weakThreshold, -90 ... -45, "dBm")
                adjustment("Candidate stability", $model.policy.stability, 5 ... 120, "s")
            }
            .formStyle(.grouped)
            .tabItem { Label("Switching", systemImage: "arrow.left.arrow.right") }

            Form {
                if model.savedProfiles.isEmpty { Text("Saved profiles appear after a successful scan.") }
                ForEach(model.savedProfiles.sorted { $0.name < $1.name }, id: \.self) { network in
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
            .formStyle(.grouped)
            .tabItem { Label("Networks", systemImage: "wifi") }
        }
        .padding(12)
        .frame(minWidth: 460, minHeight: 295)
    }

    private func adjustment(_ label: String, _ binding: Binding<Double>, _ limits: ClosedRange<Double>, _ unit: String) -> some View {
        Stepper(value: binding, in: limits) {
            LabeledContent(label, value: "\(Int(binding.wrappedValue)) \(unit)")
        }
    }
}

private struct HistoryView: View {
    let model: NetworkMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Signal Strength").font(.headline)
            if model.measurements.isEmpty {
                Text("Waiting for measurements.").foregroundStyle(.secondary)
            } else {
                Chart(model.measurements) { measurement in
                    PointMark(x: .value("Time", measurement.date), y: .value("Signal (dBm)", measurement.rssi))
                        .symbolSize(11)
                }
                .chartYAxisLabel("dBm")
                .chartYScale(domain: -100 ... -20)
                .frame(height: 150)
                .accessibilityLabel("Wi-Fi signal history in dBm")
            }
            Text("Session Events").font(.headline)
            List(Array(model.events.enumerated()), id: \.offset) { _, message in
                Text(message).textSelection(.enabled)
            }
        }
        .padding()
        .frame(minWidth: 485, minHeight: 365)
    }
}

#else
@main
enum SwitchNETApp {
    static func main() { print("The SwitchNET menu bar application requires macOS.") }
}
#endif
