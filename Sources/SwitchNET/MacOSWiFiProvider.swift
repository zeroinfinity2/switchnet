#if os(macOS)
import CoreWLAN
import Foundation
import SwitchNETCore

struct MacOSWiFiProvider: WiFiProvider {
    private let queue = DispatchQueue(label: "local.switchnet.corewlan", qos: .utility)

    func sample() async -> Link {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: Self.readLink()) }
        }
    }

    func scan() async throws -> Scan {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try Self.readScan() }) }
        }
    }

    private static func readLink() -> Link {
        guard let interface = CWWiFiClient.shared().interface() else { return Link(state: .unavailable) }
        guard interface.powerOn() else { return Link(state: .disabled) }

        let ssid = interface.ssidData()
        let security = interface.security()
        let rssi = interface.rssiValue()
        let rate = interface.transmitRate()
        let state: RadioState = ssid != nil || rssi < 0 || rate > 0 ? .connected : .disconnected
        return Link(state: state, network: ssid.map { NetworkID(ssid: $0, security: security.rawValue) },
                    bssid: interface.bssid(), signal: signal(rssi, interface.noiseMeasurement(), interface.wlanChannel()),
                    rate: rate > 0 ? rate : nil)
    }

    private static func readScan() throws -> Scan {
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else {
            return Scan(known: [], nearby: [])
        }
        let networks = try interface.scanForNetworks(withName: nil)
        guard let configuration = interface.configuration() else { throw ScanError.profilesUnavailable }
        let profiles = configuration.networkProfiles.compactMap { $0 as? CWNetworkProfile }
        let securityByID = Dictionary(profiles.compactMap { profile -> (NetworkID, CWSecurity)? in
            guard let ssid = profile.ssidData, profile.security != .unknown else { return nil }
            return (NetworkID(ssid: ssid, security: profile.security.rawValue), profile.security)
        }, uniquingKeysWith: { existing, _ in existing })
        let profilesBySSID = Dictionary(grouping: securityByID.keys, by: \.ssid)
        let nearby = networks.flatMap { network -> [Candidate] in
            guard let ssid = network.ssidData else { return [] }
            return (profilesBySSID[ssid] ?? []).compactMap { id in
                guard let security = securityByID[id], network.supportsSecurity(security) else { return nil }
                return Candidate(network: id, bssid: network.bssid,
                                 signal: signal(network.rssiValue, network.noiseMeasurement, network.wlanChannel))
            }
        }
        return Scan(known: Set(securityByID.keys), nearby: nearby)
    }

    private static func signal(_ rssi: Int, _ noise: Int, _ channel: CWChannel?) -> Signal {
        let band: String? = switch channel?.channelBand.rawValue {
        case 1: "2.4 GHz"
        case 2: "5 GHz"
        case 3: "6 GHz"
        default: nil
        }
        return Signal(rssi: rssi < 0 ? rssi : nil, noise: noise < 0 ? noise : nil,
                      band: band, channel: channel?.channelNumber)
    }

    private enum ScanError: Error { case profilesUnavailable }
}
#endif
