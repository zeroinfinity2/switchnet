import Foundation

public actor MockWiFiProvider: WiFiProvider {
    public enum Scenario: String, CaseIterable, Sendable {
        case stronger = "Stronger candidate"
        case healthy = "Healthy connection"
        case fluctuating = "Fluctuating candidate"
        case disconnected = "Disconnected"
        case disabled = "Wi-Fi off"
        case empty = "No saved networks"
        case redacted = "Identifiers unavailable"
    }

    public let scenario: Scenario
    private var scans = 0
    private let home = NetworkID(ssid: Data("Home_5G".utf8), security: 4)
    private let studio = NetworkID(ssid: Data("Home_EXT".utf8), security: 4)

    public init(scenario: Scenario = .stronger) { self.scenario = scenario }

    public func sample() -> Link {
        switch scenario {
        case .disabled: return Link(state: .disabled)
        case .disconnected: return Link(state: .disconnected)
        default:
            return Link(state: .connected, network: scenario == .redacted ? nil : home,
                        bssid: scenario == .redacted ? nil : "02:00:00:00:00:01",
                        signal: Signal(rssi: scenario == .healthy ? -56 : -74,
                                       noise: -94, band: "5 GHz", channel: 36), rate: 432)
        }
    }

    public func scan() -> Scan {
        scans += 1
        let rssi = scenario == .fluctuating && scans.isMultiple(of: 2) ? -72 : -56
        let candidate = Candidate(network: studio, bssid: "02:00:00:00:00:02",
                                  signal: Signal(rssi: rssi, noise: -96, band: "5 GHz", channel: 44, channelWidthMHz: 80),
                                  supportedPHYs: [.wifi4, .wifi5, .wifi6])
        return Scan(known: scenario == .empty ? [] : [home, studio], nearby: [candidate])
    }
}
