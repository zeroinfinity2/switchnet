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
| Authorization state | Core Location returned `notDetermined` in this baseline probe. The app requests authorization only on user action. |
| Administration policy | `requireAdministratorForAssociation` was false. An attempted association is needed to establish whether an OS prompt, additional access or restrictions apply in practice. |
| Background app | The prototype launched as an accessory process with simulated data before the authorized run below. |

CoreWLAN's SDK headers document location gating for Wi-Fi identifiers. Treat every identifier as optional even when metrics are available. Use the standard Core Location workflow with both macOS usage descriptions included in the app bundle. [CoreWLAN](https://developer.apple.com/documentation/corewlan) · [Core Location authorization](https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services)

## Authorized live monitoring and wake

A locally ad hoc signed copy of the app on the same Mac used a separate test bundle identifier and aggregate-only instrumentation. The user granted Location Services from the popover. Before the grant, the live app reported RSSI, noise, channel, band and transmit rate with the current SSID and BSSID redacted. After the grant, the app read both identifiers, found 15 remembered profiles and displayed three nearby saved alternatives. All three had BSSIDs.

Scans completed with the popover closed and the app inactive. During a physical sleep/wake cycle the monitor suspended, cleared the displayed scan results and refreshed them within about one second of the wake notification. The first refresh restored all three alternatives. The Wi-Fi route was available in the samples immediately before sleep and after wake. The read-only provider was used throughout.

Completed scan calls took either roughly 45–55 ms or 3.6 seconds in this run, with differing result counts. The app measures when each call completed. The time of completion does not establish when individual RF observations were made. Verify observation freshness before using repeated scans as evidence for automatic association. Lock-screen behavior, denial and revocation after a grant, and other macOS versions remain untested.

## Live connectivity checks

On December 18, 2026, the production connectivity probes ran in a temporary Apple Development–signed app bundle using SwitchNET's app identity. The Wi-Fi path was available. A gateway connection on TCP port 443 received a refusal after 11 ms. An HTTPS HEAD request to `https://example.com` returned HTTP 200 after 138 ms. The results demonstrate independent gateway-service and endpoint outcomes on this host. The endpoint timing includes request setup and response time and does not measure internet throughput or packet loss. The normal SwitchNET app was restored after the test.

## VPN detection

The public SystemConfiguration connection API exposes status for connection-oriented services and documents limited protocol coverage. SwitchNET queries supported IPSec and PPP VPN services and also inspects up interfaces using `getifaddrs`. Tunnel-name observations are labeled **Possible VPN** because they can belong to other macOS services. Missing observations are labeled **No VPN detected**, with incomplete inspection labeled **VPN status unknown**. The read-only provider returned **Possible VPN** on this Mac. This verifies observation of a tunnel interface, and the VPN application's connected state still needs user confirmation. [Apple connection API](https://developer.apple.com/documentation/systemconfiguration/scnetworkconnection-g7e)

SwitchNET's default behavior pauses recommendations and probes for active or uncertain status. Users can explicitly allow continued recommendations. Real connection/disconnection transitions and coverage of individual third-party VPN clients require further validation.

## Open association questions

The user confirmed that a SwitchNET-owned stored credential remained readable after restarting the normal signed app without another administrator-password prompt. This verifies restart persistence and access to the tested copy on this Mac. It does not verify Wi-Fi association, rollback, locked-Keychain behavior or access after a signing identity change.

The opt-in storage implementation uses the public SecItem API with the file-based user Keychain and default creator-trust access controls. A signed synthetic test inserted two isolated entries, preserved an existing value on duplicate import, read both values after rebuilding and re-signing with the same identity, and removed all fixtures. It completed without additional interaction. This verifies access to app-created copies on this host, not real Wi-Fi import or association. The source Wi-Fi item's ACL was untouched. [Storage details](credential-storage.md), [Apple Keychain implementations](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)
The user confirmed a successful lookup through the System keychain in the normal signed app. Each lookup requested the Mac administrator username and password. The User keychain returned “No credential found.” This establishes credential retrieval after interactive administrator authorization for the tested entry and domain. It does not establish prompt-free access, association success or behavior for every saved network. The current lookup path is not verified for unattended switching. This result was reported by the user; the app did not persist credential-test results or passwords.

The optional saved-credential experiment now calls public `CWKeychainFindWiFiPassword` only after per-request confirmation for one selected saved personal-network profile and domain. The local SDK header documents the password output parameter and OSStatus result. The implementation releases the output within a worker autorelease pool and returns status only. Automated and injected-service tests exercised this boundary without invoking a real lookup. Credential retrieval and the OS prompt sequence remain unverified on hardware. This is separate from the read-only readiness inspection. [Credential lookup API](https://developer.apple.com/documentation/corewlan/cwkeychainfindwifipassword%28_%3A_%3A_%3A%29)

The read-only readiness provider was exercised in a temporary Apple Development–signed bundle on the development Mac. It read 15 profiles with security codes 0, 3 and 13, but returned no identifiable nearby saved alternatives. Core Location reported authorization code 3 while the current SSID and BSSID were redacted before and after inspection. Authorization status alone therefore did not establish identifier visibility in this temporary process. No permission prompt was requested. The inspector used a synthetic absent target to exercise rejection and reported missing current identity, an unknown and absent candidate, VPN uncertainty and the explicit-WPA2 test-scope restriction. No credential lookup or association was attempted. A successful observational preflight in the normal app and all real joins remain pending. See the [controlled association test plan](controlled-association-testing.md).

- Apple documents a passphrase argument for its personal-network association method and warns that an administrator password may be required. The optional Swift argument alone does not establish saved-credential reuse for secured networks. Public CoreWLAN keychain APIs are a distinct credential-access path with user and system access controls. Silent reuse, behavior with a nil password, and the authorization sequence remain unverified. [Association API](https://developer.apple.com/documentation/corewlan/cwinterface/associate%28to%3Apassword%3A%29)
- Association accepts a scanned `CWNetwork` with a potentially visible BSSID. The API documentation does not guarantee that the interface will select or remain on that BSSID. Test with two authorized access points sharing SSID and security, record the resulting BSSID, and test subsequent roaming before exposing explicit BSSID selection. [CWNetwork](https://developer.apple.com/documentation/corewlan/cwnetwork)
- Use a controlled test Mac with alternate connectivity and an approved pair of saved networks. Verify authorized foreground and background scans first. Test secured association, administrative prompts, identity and local IP verification, and rollback before enabling the connection controller. Record the OS, security mode, permission state and policy for every run.
- Apple's iOS APIs limit general Wi-Fi scanning and configuration. A future iPhone app can share the core but requires its own capability scope and device tests. [Apple TN3111](https://developer.apple.com/documentation/technotes/tn3111-ios-wifi-api-overview)
