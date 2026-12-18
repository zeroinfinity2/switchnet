# macOS API feasibility

## Environment

The December 18, 2026 probe used an Apple Silicon Mac running macOS 26.7.1 (25G241), Apple Swift 6.3.3 and the Command Line Tools macOS 26.5 SDK. Full Xcode and an iPhone SDK were unavailable. The app binary declares macOS 14.0 as its minimum. Runtime verification on 14 and 15 requires additional hosts.

The unbundled, read-only probe returned no interface inside the command sandbox. A run in the same logged-in session outside that sandbox returned the observations below. The probe made no authorization request, credential lookup or association call.

## Observed results

| Check | Result |
| --- | --- |
| Remembered profiles | `CWInterface.configuration()?.networkProfiles` returned 15 profiles with SSID bytes. Four profiles matched a nearby result by SSID bytes and supported security. This verifies the CoreWLAN profile list on this host. Its coverage of all credentials or managed profiles is unknown. |
| Nearby scan | A broadcast scan returned 28 entries in about 3.5 seconds. All 28 had SSID bytes, RSSI, noise and channel data. All reported WPA2 Personal as a supported security type. Zero returned BSSIDs. |
| Current connection | Wi-Fi was on. The interface returned −68 dBm RSSI, −93 dBm noise, 5 GHz channel 161, security enum 4 and a 144 Mbps transmit rate. SSID and BSSID were redacted. |
| Authorization state | Core Location returned `notDetermined`. The app requests authorization only on user action. The granted, denied and revoked paths need a signed-bundle test in the logged-in GUI. |
| Administration policy | `requireAdministratorForAssociation` was false. An attempted association is needed to establish whether an OS prompt, additional access or restrictions apply in practice. |
| Background app | The prototype launched as an accessory process with simulated data. Authorized live scans with the popover closed, wake refresh and lock-screen behavior still require GUI testing. |

CoreWLAN's SDK headers document location gating for Wi-Fi identifiers. Treat every identifier as optional even when metrics are available. Use the standard Core Location workflow with both macOS usage descriptions included in the app bundle. [CoreWLAN](https://developer.apple.com/documentation/corewlan) · [Core Location authorization](https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services)

## Open association questions

- Apple documents a passphrase argument for its personal-network association method and warns that an administrator password may be required. The optional Swift argument alone does not establish saved-credential reuse for secured networks. Public CoreWLAN keychain APIs are a distinct credential-access path with user and system access controls. Silent reuse, behavior with a nil password, and the authorization sequence remain unverified. [Association API](https://developer.apple.com/documentation/corewlan/cwinterface/associate%28to%3Apassword%3A%29)
- Association accepts a scanned `CWNetwork` with a potentially visible BSSID. The API documentation does not guarantee that the interface will select or remain on that BSSID. Test with two authorized access points sharing SSID and security, record the resulting BSSID, and test subsequent roaming before exposing explicit BSSID selection. [CWNetwork](https://developer.apple.com/documentation/corewlan/cwnetwork)
- Use a controlled test Mac with alternate connectivity and an approved pair of saved networks. Verify authorized foreground and background scans first. Test secured association, administrative prompts, identity and local IP verification, and rollback before enabling the connection controller. Record the OS, security mode, permission state and policy for every run.
- Apple's iOS APIs limit general Wi-Fi scanning and configuration. A future iPhone app can share the core but requires its own capability scope and device tests. [Apple TN3111](https://developer.apple.com/documentation/technotes/tn3111-ios-wifi-api-overview)
