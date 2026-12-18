import CoreWLAN
import CoreLocation
import Foundation

let location = CLLocationManager()
print("location authorization code:", location.authorizationStatus.rawValue)
if let w = CWWiFiClient.shared().interface() {
    let c = w.configuration()
    let profiles = c?.networkProfiles.compactMap { $0 as? CWNetworkProfile } ?? []
    let s = w.rssiValue(), n = w.noiseMeasurement()
    print("power:", w.powerOn(), "current SSID/BSSID visible:", w.ssidData() != nil, w.bssid() != nil)
    print("RSSI/noise:", s, n, "channel/band:", w.wlanChannel()?.channelNumber ?? 0, w.wlanChannel()?.channelBand.rawValue ?? 0, "security:", w.security().rawValue, "rate:", w.transmitRate())
    print("configuration:", c != nil, "profile count:", profiles.count, "profiles with SSID:", profiles.filter { $0.ssidData != nil }.count, "admin policy:", c?.requireAdministratorForAssociation as Any)
    do {
        let start = Date()
        let networks = try w.scanForNetworks(withName: nil)
        print("scan:", networks.count, "seconds:", Date().timeIntervalSince(start))
        print("SSID/BSSID:", networks.filter { $0.ssidData != nil }.count, networks.filter { $0.bssid != nil }.count)
        print("RSSI/noise/channel/security available:", networks.filter { $0.rssiValue < 0 }.count, networks.filter { $0.noiseMeasurement < 0 }.count, networks.filter { $0.wlanChannel != nil }.count, networks.filter { $0.supportsSecurity(.wpa2Personal) }.count, "(WPA2 Personal)")
        print("matched profiles:", profiles.filter { profile in networks.contains { $0.ssidData != nil && $0.ssidData == profile.ssidData && $0.supportsSecurity(profile.security) } }.count)
    } catch {
        print("scan error:", (error as NSError).domain, (error as NSError).code)
    }
} else { print("no Wi-Fi interface") }
