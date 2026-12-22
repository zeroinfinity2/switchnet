#if os(macOS)
import Foundation
import Observation
import OSLog
import SwitchNETCore
import UserNotifications

@MainActor @Observable
final class RecommendationNotifications {
    enum Permission {
        case available, blocked, undetermined
    }

    private static let enabledKey = "recommendationNotifications"
    private static let lastAlertKey = "lastRecommendationNotification"
    private static let requestID = "switchnet.recommendation"

    private(set) var enabled: Bool
    private(set) var permission: Permission = .undetermined
    private(set) var requesting = false
    private(set) var requestFailed = false
    private(set) var sendingTest = false
    private(set) var testStatus: String?

    @ObservationIgnored private let center: UNUserNotificationCenter?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var gate: RecommendationAlertGate
    @ObservationIgnored private var delivery: Task<Void, Never>?
    @ObservationIgnored private var scheduling = false
    @ObservationIgnored private let logger = Logger(subsystem: "local.switchnet", category: "recommendation-alerts")

    init(defaults: UserDefaults, simulation: Bool) {
        let available = !simulation && Bundle.main.bundleURL.pathExtension == "app"
        center = available ? UNUserNotificationCenter.current() : nil
        enabled = available && defaults.bool(forKey: Self.enabledKey)
        self.defaults = defaults
        gate = RecommendationAlertGate(lastAlert: defaults.object(forKey: Self.lastAlertKey) as? Date)
    }

    var available: Bool { center != nil }

    nonisolated static let hotspotCategory = "switchnet.hotspot"
    nonisolated static let hotspotSwitchAction = "switchnet.hotspot.switch"
    nonisolated static let hotspotDeclineAction = "switchnet.hotspot.decline"
    private static let hotspotRequestID = "switchnet.hotspot"

    func installDelegate(_ delegate: any UNUserNotificationCenterDelegate) {
        center?.delegate = delegate
        center?.setNotificationCategories([UNNotificationCategory(
            identifier: Self.hotspotCategory,
            actions: [UNNotificationAction(identifier: Self.hotspotSwitchAction, title: "Switch"),
                      UNNotificationAction(identifier: Self.hotspotDeclineAction, title: "Not now")],
            intentIdentifiers: [])])
    }

    /// Asks to join a hotspot. Sent whenever macOS allows SwitchNET notifications, since it is a question
    /// rather than a recommendation; the menu bar asks too.
    func askToJoinHotspot(named name: String) {
        guard let center else { return }
        Task {
            await refreshPermission()
            guard permission == .available else { return }
            let content = UNMutableNotificationContent()
            content.title = "Join personal hotspot?"
            content.body = "No better Wi-Fi is available. Joining \(name) uses its cellular data."
            content.categoryIdentifier = Self.hotspotCategory
            try? await center.add(UNNotificationRequest(identifier: Self.hotspotRequestID, content: content, trigger: nil))
        }
    }

    func withdrawHotspotQuestion() {
        center?.removeDeliveredNotifications(withIdentifiers: [Self.hotspotRequestID])
        center?.removePendingNotificationRequests(withIdentifiers: [Self.hotspotRequestID])
    }

    func refreshPermission() async {
        guard let center else { return }
        permission = Self.permission(for: await center.notificationSettings())
    }

    func setEnabled(_ value: Bool) {
        guard center != nil, !requesting, value != enabled else { return }
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        requestFailed = false
        if value { requestPermission() }
        else { cancelDelivery() }
    }

    func requestPermission() {
        guard let center, enabled, !requesting else { return }
        requestFailed = false
        requesting = true
        Task {
            defer { requesting = false }
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                do { _ = try await center.requestAuthorization(options: [.alert]) }
                catch { requestFailed = true }
            }
            await refreshPermission()
        }
    }

    func sendTest() {
        guard let center, !sendingTest, !requesting else { return }
        sendingTest = true
        testStatus = nil
        Task {
            defer { sendingTest = false }
            do {
                let settings = await center.notificationSettings()
                if settings.authorizationStatus == .notDetermined {
                    _ = try await center.requestAuthorization(options: [.alert])
                }
                await refreshPermission()
                guard permission == .available else {
                    testStatus = "Allow SwitchNET in System Settings → Notifications, then try again."
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = "SwitchNET test notification"
                content.body = "Notifications are working. Click to open Connection History."
                try await center.add(UNNotificationRequest(identifier: "switchnet.test", content: content, trigger: nil))
                testStatus = "Test sent. Check your banners or Notification Center."
            } catch {
                testStatus = "Couldn’t send the test notification."
            }
        }
    }

    func observe(_ decision: Decision) {
        guard gate.observe(decision) else { return }
        cancelDelivery()
        guard let center, enabled, !requesting, gate.isReady(at: .now) else { return }
        delivery = Task { [weak self] in
            let settings = await center.notificationSettings()
            guard !Task.isCancelled, let self, enabled, !scheduling, gate.isReady(at: .now) else { return }
            permission = Self.permission(for: settings)
            guard permission == .available else { return }

            scheduling = true
            defer { scheduling = false }
            let content = UNMutableNotificationContent()
            content.title = "Wi-Fi recommendation"
            content.body = "SwitchNET found a saved alternative. View the reason in Connection History."
            do {
                try await center.add(UNNotificationRequest(identifier: Self.requestID, content: content, trigger: nil))
                let sentAt = Date.now
                gate.markScheduled(at: sentAt)
                defaults.set(sentAt, forKey: Self.lastAlertKey)
            } catch {
                logger.error("macOS could not schedule a recommendation notification.")
            }
        }
    }

    /// Tells the user SwitchNET changed their network, outside the recommendation gate.
    func announceAutomaticSwitch(_ message: String, succeeded: Bool) {
        guard let center, enabled else { return }
        Task {
            await refreshPermission()
            guard permission == .available else { return }
            let content = UNMutableNotificationContent()
            content.title = succeeded ? "Wi-Fi switched" : "Automatic switch did not complete"
            content.body = message
            try? await center.add(UNNotificationRequest(identifier: "switchnet.automatic", content: content, trigger: nil))
        }
    }

    func cancelDelivery() {
        delivery?.cancel()
        delivery = nil
        center?.removePendingNotificationRequests(withIdentifiers: [Self.requestID])
    }

    private static func permission(for settings: UNNotificationSettings) -> Permission {
        switch settings.authorizationStatus {
        case .notDetermined:
            .undetermined
        case .authorized, .provisional, .ephemeral:
            settings.alertSetting == .enabled || settings.notificationCenterSetting == .enabled ? .available : .blocked
        default:
            .blocked
        }
    }
}
#endif
