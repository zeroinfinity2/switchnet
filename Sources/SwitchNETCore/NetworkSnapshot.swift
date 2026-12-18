import Foundation

/// SSIDs are byte strings. Display names are never used for profile matching.
public struct NetworkID: Codable, Hashable, Sendable {
    public let ssid: Data
    public let security: Int

    public init(ssid: Data, security: Int) {
        self.ssid = ssid
        self.security = security
    }

    public var name: String { String(data: ssid, encoding: .utf8) ?? "Non-UTF-8 network" }
}

public enum RadioState: Sendable {
    case unavailable, disabled, disconnected, connected
}

public struct Signal: Sendable {
    public let rssi: Int?
    public let noise: Int?
    public let band: String?
    public let channel: Int?
    public let channelWidthMHz: Int?

    public init(rssi: Int?, noise: Int? = nil, band: String? = nil, channel: Int? = nil, channelWidthMHz: Int? = nil) {
        self.rssi = rssi
        self.noise = noise
        self.band = band
        self.channel = channel
        self.channelWidthMHz = channelWidthMHz
    }

    public var snr: Int? {
        guard let rssi, let noise, rssi >= noise else { return nil }
        return rssi - noise
    }
}

public enum WiFiPHY: Int, CaseIterable, Sendable {
    case legacy, wifi4, wifi5, wifi6, wifi7

    public var label: String {
        switch self {
        case .legacy: "802.11a/b/g"
        case .wifi4: "Wi-Fi 4"
        case .wifi5: "Wi-Fi 5"
        case .wifi6: "Wi-Fi 6"
        case .wifi7: "Wi-Fi 7"
        }
    }
}

public struct Link: Sendable {
    public let state: RadioState
    public let network: NetworkID?
    public let bssid: String?
    public let signal: Signal
    public let rate: Double?

    public init(state: RadioState, network: NetworkID? = nil, bssid: String? = nil,
                signal: Signal = Signal(rssi: nil), rate: Double? = nil) {
        self.state = state
        self.network = network
        self.bssid = bssid
        self.signal = signal
        self.rate = rate
    }
}

public struct Candidate: Sendable {
    public let network: NetworkID
    public let bssid: String?
    public let signal: Signal
    public let supportedPHYs: Set<WiFiPHY>

    public init(network: NetworkID, bssid: String?, signal: Signal, supportedPHYs: Set<WiFiPHY> = []) {
        self.network = network
        self.bssid = bssid
        self.signal = signal
        self.supportedPHYs = supportedPHYs
    }
}

public struct Scan: Sendable {
    public let known: Set<NetworkID>
    public let nearby: [Candidate]

    public init(known: Set<NetworkID>, nearby: [Candidate]) {
        self.known = known
        self.nearby = nearby
    }
}

/// Read-only contract. Future association capabilities belong in a separate interface.
public protocol WiFiProvider: Sendable {
    func sample() async -> Link
    func scan() async throws -> Scan
}

public struct NetworkSnapshot: Sendable {
    public let link: Link
    public let identifiersAvailable: Bool
    public let date: Date

    public init(link: Link, identifiersAvailable: Bool, date: Date) {
        self.link = link
        self.identifiersAvailable = identifiersAvailable
        self.date = date
    }
}
