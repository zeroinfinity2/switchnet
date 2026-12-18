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
        popover.contentViewController = NSHostingController(rootView: QuickLookPopover(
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
        if settings == nil {
            settings = window("SwitchNET Settings", SettingsView(model: model, showHistory: { [weak self] in
                self?.showHistory()
            }))
        }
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
