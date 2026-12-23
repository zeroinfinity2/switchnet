import Foundation

/// Keeps SwitchNET from quitting while it has Wi-Fi turned off.
public final class WiFiRestartGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var restarting = false
    private var quitting = false

    public init() {}

    /// Returns false once the app is quitting, when Wi-Fi must be left alone.
    public func begin() -> Bool {
        lock.withLock {
            restarting = !quitting
            return restarting
        }
    }

    public func end() { lock.withLock { restarting = false } }

    /// Refuses new restarts. Returns whether one is still in progress.
    public func prepareToQuit() -> Bool {
        lock.withLock {
            quitting = true
            return restarting
        }
    }

    public func waitUntilFinished() async {
        while lock.withLock({ restarting }) { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
