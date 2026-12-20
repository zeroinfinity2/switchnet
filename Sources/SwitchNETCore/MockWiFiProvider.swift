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
        case vpnActive = "VPN active"
        case vpnPossible = "Possible VPN"
        case vpnUnknown = "VPN status unknown"
        case selfAssigned = "Self-assigned address"

        public var vpnStatus: VPNStatus {
            switch self {
            case .vpnActive: .active
            case .vpnPossible: .possible
            case .vpnUnknown: .unknown
            default: .notDetected
            }
        }

        public var localNetworkState: LocalNetworkStatus.State {
            self == .selfAssigned ? .selfAssigned : .configured
        }
    }

    public let scenario: Scenario
    private var scans = 0
    private static let home = NetworkID(ssid: Data("Home_5G".utf8), security: 4)
    private static let studio = NetworkID(ssid: Data("Home_EXT".utf8), security: 4)
    private static let homeBSSID = "02:00:00:00:00:01"
    private static let studioBSSID = "02:00:00:00:00:02"

    public init(scenario: Scenario = .stronger) { self.scenario = scenario }

    public func sample() -> Link {
        switch scenario {
        case .disabled: return Link(state: .disabled)
        case .disconnected: return Link(state: .disconnected)
        default:
            return Link(state: .connected, network: scenario == .redacted ? nil : Self.home,
                        bssid: scenario == .redacted ? nil : Self.homeBSSID,
                        signal: Signal(rssi: scenario == .healthy ? -56 : -74,
                                       noise: -94, band: "5 GHz", channel: 36), rate: 432)
        }
    }

    public func scan() -> Scan {
        scans += 1
        let rssi = scenario == .fluctuating && scans.isMultiple(of: 2) ? -72 : -56
        let candidate = Candidate(network: Self.studio, bssid: Self.studioBSSID,
                                  signal: Signal(rssi: rssi, noise: -96, band: "5 GHz", channel: 44, channelWidthMHz: 80),
                                  supportedPHYs: [.wifi4, .wifi5, .wifi6])
        return Scan(known: scenario == .empty ? [] : [Self.home, Self.studio], nearby: [candidate])
    }

    public static func exampleProfiles(at date: Date) -> PerformanceProfiles {
        var profiles = PerformanceProfiles()
        for offset in 0 ..< 12 {
            let observed = date.addingTimeInterval(Double(offset - 12) * 5)
            let home = Link(state: .connected, network: Self.home, bssid: homeBSSID,
                            signal: Signal(rssi: offset.isMultiple(of: 2) ? -70 : -79, noise: -94), rate: 432)
            let studio = Link(state: .connected, network: Self.studio, bssid: studioBSSID,
                              signal: Signal(rssi: -56, noise: -96), rate: 840)
            profiles.record(home, at: observed)
            profiles.record(studio, at: observed)
            if offset.isMultiple(of: 3) {
                profiles.recordGateway(ConnectivityCheck(target: .gateway, outcome: .connected,
                                                          milliseconds: 34, tcpPort: 443), on: home, at: observed)
                profiles.recordGateway(ConnectivityCheck(target: .gateway, outcome: .connected,
                                                          milliseconds: 12, tcpPort: 443), on: studio, at: observed)
            }
        }
        return profiles
    }
}
