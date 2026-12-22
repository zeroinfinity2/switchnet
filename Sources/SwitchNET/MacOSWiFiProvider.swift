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

    func associationPreflight(candidate: NetworkID, authorized: Bool, policy: SwitchingPolicy, vpnStatus: VPNStatus,
                              allowDisconnected: Bool = false) async -> AssociationPreflight {
        await withCheckedContinuation { continuation in
            queue.async {
                let before = Self.readLink()
                let interface = CWWiFiClient.shared().interface()
                let configuration = interface?.configuration()
                let profiles = configuration?.networkProfiles.compactMap { $0 as? CWNetworkProfile } ?? []
                let supported = Set(profiles.compactMap { profile -> NetworkID? in
                    // WPA/WPA2 and WPA2/WPA3 profiles take the same passphrase as WPA2 Personal.
                    guard AssociationScope.securityTypes.contains(profile.security.rawValue),
                          let ssid = profile.ssidData else { return nil }
                    return NetworkID(ssid: ssid, security: profile.security.rawValue)
                })
                let scannable = before.state == .connected || (allowDisconnected && before.state == .disconnected)
                var scan = authorized && scannable ? try? Self.readScan() : nil
                // A Mac connected on one band can skip channels of another in a general scan.
                // Probe by name for either network it missed, such as a weak current one, before reporting it absent.
                for network in [candidate, before.network].compactMap({ $0 }) {
                    if let general = scan, !general.nearby.contains(where: { $0.network == network }),
                       let directed = try? Self.readScan(ssid: network.ssid) {
                        scan = Scan(known: general.known, nearby: general.nearby + directed.nearby)
                    }
                }
                let after = Self.readLink()
                var report = AssociationPreflight(
                    link: after, scan: scan, candidate: candidate, locationAuthorized: authorized,
                    connectionUnchanged: before.state == after.state && before.network == after.network
                        && before.bssid == after.bssid,
                    administratorRequired: configuration?.requireAdministratorForAssociation,
                    supportedTestNetworks: supported, policy: policy, vpnStatus: vpnStatus,
                    allowDisconnected: allowDisconnected
                )
                if report.issues.contains(.candidateNotNearby) {
                    report.candidateScanNote = Self.scanNote(for: candidate, interface: interface)
                }
                continuation.resume(returning: report)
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

    /// Uses the results of the scan just made; never names networks or access points.
    private static func scanNote(for candidate: NetworkID, interface: CWInterface?) -> String {
        let all = interface?.cachedScanResults() ?? []
        let matches = all.filter { $0.ssidData == candidate.ssid }
        guard !matches.isEmpty else {
            return "Neither a general scan nor a scan for this network's name found it. It may be out of range or not broadcasting; check the Wi-Fi menu and try again."
        }
        let security = CWSecurity(rawValue: candidate.security) ?? .unknown
        let channels = Set(matches.compactMap { $0.wlanChannel?.channelNumber }).sorted().map(String.init).joined(separator: ", ")
        let supported = securityNames.filter { item in matches.contains { $0.supportsSecurity(item.0) } }.map(\.1)
        return "A scan saw this name on \(matches.count) access point(s), channel \(channels), "
            + "advertising \(supported.isEmpty ? "no recognized security" : supported.joined(separator: ", ")). "
            + (matches.contains { $0.supportsSecurity(security) } ? "" : "None matched the saved profile's security.")
    }

    private static let securityNames: [(CWSecurity, String)] = [
        (.none, "open"), (.wpaPersonal, "WPA"), (.wpaPersonalMixed, "WPA/WPA2"), (.wpa2Personal, "WPA2"),
        (.personal, "Personal"), (.wpa3Personal, "WPA3"), (.wpa3Transition, "WPA2/WPA3")
    ]

    /// - Parameter ssid: Probe for one network by name instead of scanning for all.
    private static func readScan(ssid: Data? = nil) throws -> Scan {
        guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else {
            return Scan(known: [], nearby: [])
        }
        let networks = try ssid.map { try interface.scanForNetworks(withSSID: $0) } ?? interface.scanForNetworks(withName: nil)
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
            let hotspot = Hotspot.advertised(in: network.informationElementData)
            return profiles.compactMap { id in
                guard let security = securityByID[id], network.supportsSecurity(security) else { return nil }
                return Candidate(network: id, bssid: network.bssid, signal: metrics, supportedPHYs: supported, isHotspot: hotspot)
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
