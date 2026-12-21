#if os(macOS)
import AppKit
import Charts
import CoreFoundation
import SwiftUI
import SwitchNETCore
import UniformTypeIdentifiers
import UserNotifications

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
final class MenuBarController: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSPopoverDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    /// Closes the popover on a click in another app. Transient behavior alone can miss it after a menu
    /// inside the popover has taken focus.
    private var outsideClickMonitor: Any?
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
        model.recommendationNotifications.installDelegate(self)
        if let button = status.button {
            button.target = self
            button.action = #selector(togglePopover)
        }
        popover.behavior = .transient
        popover.delegate = self
        let content = NSHostingController(rootView: QuickLookPopover(
            model: model, settings: { [weak self] in self?.showSettings() },
            history: { [weak self] in self?.showHistory() },
            about: { [weak self] in self?.showAbout() }
        ))
        // Report size changes to the popover, which resizes around its anchor. Without this the hosting view
        // resizes the window from its bottom edge, so a shrinking list left the popover hanging below the menu bar.
        content.sizingOptions = [.preferredContentSize]
        popover.contentViewController = content
        model.onStatusChange = { [weak self] in self?.updateStatus() }
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        updateStatus()
        model.start()
        if ProcessInfo.processInfo.arguments.contains("--test-notification") {
            showSettings()
            model.recommendationNotifications.sendTest()
            Task {
                while model.recommendationNotifications.sendingTest {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                print(model.recommendationNotifications.testStatus ?? "Test notification unavailable.")
                fflush(stdout)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        guard response.notification.request.content.categoryIdentifier == RecommendationNotifications.hotspotCategory else {
            await showHistory()
            return
        }
        await MainActor.run {
            switch action {
            case RecommendationNotifications.hotspotSwitchAction: model.acceptHotspotOffer()
            case RecommendationNotifications.hotspotDeclineAction: model.declineHotspotOffer()
            default: togglePopover()
            }
        }
    }

    @objc private func sleep() { model.setSleeping(true) }
    @objc private func wake() { model.setSleeping(false) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.stop()
        guard let save = model.history.saveOnQuit() else { return .terminateNow }
        Task.detached {
            await save.value
            // AppKit spins a modal run loop while waiting for the termination reply.
            let runLoop = CFRunLoopGetMain()
            CFRunLoopPerformBlock(runLoop, RunLoop.Mode.modalPanel.rawValue as CFString) {
                MainActor.assumeIsolated { sender.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(runLoop)
        }
        return .terminateLater
    }

    @objc private func togglePopover() {
        guard let button = status.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            popover.contentViewController?.view.layoutSubtreeIfNeeded()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePopover() }
            }
        }
    }

    /// `performClose` can be refused while the popover is animating or a menu is tracking; `close` cannot.
    private func closePopover() {
        popover.performClose(nil)
        if popover.isShown { popover.close() }
        removeOutsideClickMonitor()
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    nonisolated func popoverDidClose(_ notification: Notification) {
        MainActor.assumeIsolated { removeOutsideClickMonitor() }
    }

    private func updateStatus() {
        guard let button = status.button else { return }
        // VoiceOver reads the state, which the icon shape alone conveys visually.
        let state = switch model.stateIcon {
        case "pause.circle": "monitoring paused"
        case "wifi.slash": "Wi-Fi off or unavailable"
        case "wifi.exclamationmark": "weak Wi-Fi signal"
        default: model.link.state == .connected ? "connected" : "not connected"
        }
        button.image = NSImage(systemSymbolName: model.stateIcon, accessibilityDescription: "SwitchNET, \(state)")
        button.imagePosition = .imageLeading
        button.title = switch model.menuText {
        case .icon: ""
        case .rssi: model.link.signal.rssi.map { " \($0) dBm" } ?? ""
        case .ssid: model.link.network.map { " \(String($0.name.prefix(24)))" } ?? ""
        }
        button.toolTip = model.decision.explanation
    }

    /// The standard About panel, with SwitchNET's purpose, credit and dedication.
    private func showAbout() {
        closePopover()
        NSApp.activate(ignoringOtherApps: true)
        let body = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.paragraphSpacing = 6
        let credits = NSMutableAttributedString()
        func add(_ text: String, _ font: NSFont = body, _ color: NSColor = .labelColor) {
            credits.append(NSAttributedString(string: text + "\n", attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: centered]))
        }
        add("Network Enhancement Tool", .boldSystemFont(ofSize: NSFont.smallSystemFontSize))
        add("SwitchNET watches your Wi-Fi, compares the saved networks around you and helps you stay on the best one: recommending, asking or switching, as you choose.", body, .secondaryLabelColor)
        add("Created by zeroinfinity2")
        add("Dedicated to Meghan, my moon and stars.", NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    private func showSettings() {
        if settings == nil {
            settings = window("SwitchNET Settings", SettingsView(model: model, showHistory: { [weak self] in
                self?.showHistory()
            }, exportDiagnostics: { [weak self] in
                self?.exportDiagnostics()
            }))
        }
        show(settings)
    }

    private func showHistory() {
        if history == nil {
            history = window("Connection History", HistoryView(store: model.history, exportDiagnostics: { [weak self] in
                self?.exportDiagnostics()
            }))
        }
        show(history)
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SwitchNET Diagnostics.json"
        panel.message = "Export signal measurements and event categories. Network names and identifiers are omitted."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let report = DiagnosticReport(
            history: model.history.snapshot,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development",
            operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            simulation: model.mock
        )
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    try report.encoded().write(to: url, options: .atomic)
                }.value
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Couldn’t export diagnostics"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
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
        closePopover()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct HistoryView: View {
    let store: HistoryStore
    let exportDiagnostics: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Signal Strength").font(.headline)
                Spacer()
                Button("Export Diagnostics…", action: exportDiagnostics)
                    .disabled(!store.isReady)
            }
            if let error = store.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            if store.snapshot.measurements.isEmpty {
                Text("Waiting for measurements.").foregroundStyle(.secondary)
            } else {
                Chart(store.snapshot.measurements) { measurement in
                    PointMark(x: .value("Time", measurement.date), y: .value("Signal (dBm)", measurement.rssi))
                        .symbolSize(11)
                }
                .chartYAxisLabel("dBm")
                .chartYScale(domain: -100 ... -20)
                .frame(height: 150)
                .accessibilityLabel("Wi-Fi signal history in dBm")
            }
            Text("Connection Events").font(.headline)
            List(store.snapshot.events.reversed()) { event in
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.summary).textSelection(.enabled)
                    Text(event.date, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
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
