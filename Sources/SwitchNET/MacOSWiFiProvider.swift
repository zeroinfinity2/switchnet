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

    func associationPreflight(candidate: NetworkID, authorized: Bool,
                              policy: SwitchingPolicy, vpnStatus: VPNStatus) async -> AssociationPreflight {
        await withCheckedContinuation { continuation in
            queue.async {
                let before = Self.readLink()
                let interface = CWWiFiClient.shared().interface()
                let configuration = interface?.configuration()
                let profiles = configuration?.networkProfiles.compactMap { $0 as? CWNetworkProfile } ?? []
                let supported = Set(profiles.compactMap { profile -> NetworkID? in
                    // WPA/WPA2 and WPA2/WPA3 profiles take the same passphrase as WPA2 Personal.
                    guard [.wpa2Personal, .wpaPersonalMixed, .wpa3Transition].contains(profile.security),
                          let ssid = profile.ssidData else { return nil }
                    return NetworkID(ssid: ssid, security: profile.security.rawValue)
                })
                let scan = authorized && before.state == .connected ? try? Self.readScan() : nil
                let after = Self.readLink()
                continuation.resume(returning: AssociationPreflight(
                    link: after, scan: scan, candidate: candidate, locationAuthorized: authorized,
                    connectionUnchanged: before.state == after.state && before.network == after.network
                        && before.bssid == after.bssid,
                    administratorRequired: configuration?.requireAdministratorForAssociation,
                    supportedTestNetworks: supported, policy: policy, vpnStatus: vpnStatus
                ))
            }
        }
    }

    static func readLink() -> Link {
        guard let interface = CWWiFiClient.shared().interface() else { return Link(state: .unavailable) }
        guard interface.powerOn() else { return Link(state: .disabled) }

        let ssid = interface.ssidData()
        let negotiated = interface.security().rawValue
        // Identify the connection by its saved profile so it matches scans and preferences.
        let profiles = Set(interface.configuration()?.networkProfiles.compactMap { item -> NetworkID? in
            guard let profile = item as? CWNetworkProfile, let ssid = profile.ssidData else { return nil }
            return NetworkID(ssid: ssid, security: profile.security.rawValue)
        } ?? [])
        let rssi = interface.rssiValue()
        let rate = interface.transmitRate()
        let state: RadioState = ssid != nil || rssi < 0 || rate > 0 ? .connected : .disconnected
        return Link(state: state, network: ssid.map {
                        NetworkID.savedProfile(ssid: $0, negotiatedSecurity: negotiated, among: profiles)
                            ?? NetworkID(ssid: $0, security: negotiated)
                    },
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
            guard let ssid = network.ssidData, let profiles = profilesBySSID[ssid] else { return [] }
            let supported = Set(phyModes.compactMap { mode, generation in
                network.supportsPHYMode(mode) ? generation : nil
            })
            let metrics = signal(network.rssiValue, network.noiseMeasurement, network.wlanChannel)
            return profiles.compactMap { id in
                guard let security = securityByID[id], network.supportsSecurity(security) else { return nil }
                return Candidate(network: id, bssid: network.bssid, signal: metrics, supportedPHYs: supported)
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
        let width: Int? = switch channel?.channelWidth {
        case .width20MHz: 20
        case .width40MHz: 40
        case .width80MHz: 80
        case .width160MHz: 160
        default: nil
        }
        return Signal(rssi: rssi < 0 ? rssi : nil, noise: noise < 0 ? noise : nil,
                      band: band, channel: channel?.channelNumber, channelWidthMHz: width)
    }

    private static let phyModes: [(CWPHYMode, WiFiPHY)] = [
        (.mode11a, .legacy), (.mode11b, .legacy), (.mode11g, .legacy),
        (.mode11n, .wifi4), (.mode11ac, .wifi5), (.mode11ax, .wifi6), (.mode11be, .wifi7)
    ]

    private enum ScanError: Error { case profilesUnavailable }
}
#endif
