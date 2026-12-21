# Testing

Run `./scripts/test.sh` from the checkout. It exposes the Swift Testing framework on the standalone Command Line Tools installation and keeps package caches local. The suite runs entirely against synthetic data.

## Verified

On macOS 26.7.1 with Swift 6.3.3, 15 Swift Testing cases passed. Coverage includes sustained improvement, marginal and fluctuating RSSI, a healthy link, smoothing, lost connection, the successful-switch and failed-candidate policy windows, excluded and unknown candidates, a detected manual change, Wi-Fi disabled, denied or redacted identifiers, stale observations, sleep invalidation and deterministic simulation. The sleep unit test exercises invalidation of recommendation evidence.

The packaged application built, passed `plutil` and strict local code-signature verification, and launched as a simulated accessory process. The deployment load command specifies macOS 14.0. OS tests on macOS 14 and 15 remain pending.

Three additional Swift Testing cases cover history retention when restoring an archive, reopening and clearing the local file, and diagnostic export without local descriptions or network identifiers. A macOS preview with simulated Wi-Fi data and a scratch archive displayed the history chart, saved a JSON report through the Save dialog, and retained existing observations while flushing a new measurement on normal quit.

Connectivity tests cover HTTPS URL validation, reading earlier event archives, and exporting gateway and endpoint results separately. A simulator smoke test verified a successful gateway connection and an HTTP 503 endpoint response, separate history events, and cancellation on sleep.

A live test on December 18, 2026 used the production probe implementation in a temporary Apple Development–signed bundle with SwitchNET's bundle identifier. The Wi-Fi path was available. The gateway refused the TCP port 443 connection after 11 ms, while a HEAD request to `https://example.com` returned HTTP 200 after 138 ms. The regular app was reopened afterward. These durations describe one TCP attempt and one HTTPS request. Gateway service availability, Local Network permission denial, timeouts, VPN behavior and repeatability across macOS versions still need live validation.

Performance tests verify separate histories for access points sharing an SSID, lower-confidence SSID fallback, expiry of old evidence, unknown performance when only RSSI is available, and archive compatibility. Optimization tests verify that presets can rank equally strong signals differently, a healthy link needs stronger performance evidence, and HTTPS failures or mismatched gateway ports do not influence latency comparisons. A simulator smoke test changed optimization profiles and verified that the monitor changed the recommendation evidence and attributed a gateway sample to the current access point. Live calibration and measured internet performance remain pending.

Saved-network preference tests cover Local only isolation, recovery after sleep and Wi-Fi power changes, manual network changes, priority when performance is close, exclusion and evidence requirements, and compatibility with earlier settings. A simulation smoke test verified that changing either saved-network use refreshed the monitor's recommendation.

Five VPN tests cover uncertain observations, default pausing during recovery, an explicit Continue setting, restarting candidate stability after a transition and loading older settings. The read-only detector returned Possible VPN on the development Mac. Live VPN toggling and individual client compatibility remain pending.

A monitor integration smoke test used an injected mock VPN provider to drive transitions while the mock Wi-Fi provider remained connected. It verified cancellation of an in-flight gateway check, blocking of endpoint checks under the pause policy, continued measurements, status refresh after wake, fresh stability observations after VPN exit and resuming recommendations under the Continue policy.

Recommendation notification tests cover alerting only for a qualified recommendation, ignoring changes to an uninterrupted recommendation and preserving the cooldown across launches. A simulator smoke test confirmed that the simulated service cannot enable or schedule notifications. The Apple Development–signed app successfully scheduled a test notification, and the user confirmed that it appeared. Clicking a notification to open History still needs a live check.

## Simulated app

```sh
./scripts/build-app.sh
open .build/SwitchNET.app --args --mock '--scenario=Fluctuating candidate'
```

Other scenario values are `Stronger candidate`, `Healthy connection`, `Disconnected`, `Wi-Fi off`, `No saved networks`, `Identifiers unavailable`, `VPN active`, `Possible VPN`, `VPN status unknown` and `Self-assigned address`. Repeat with the default scenario and observe the status, signal history and eventual recommendation. Quit before changing scenarios.

For example, launch with `open .build/SwitchNET.app --args --mock '--scenario=VPN active'`. In Connectivity settings, the default VPN policy should pause recommendations and connectivity checks while measurements continue. Choose Continue recommendations and wait for fresh stability observations. Simulation uses synthetic connectivity responses.

## Live read-only probe

```sh
swift -module-cache-path .build/probe-modules scripts/corewlan-probe.swift
```

Run from a logged-in session with access to Wi-Fi hardware. The probe prints only aggregate counts, radio measurements and API error domain/code. See the [observed results](macOS-api-findings.md).

On the same host, an ad hoc signed test bundle verified the Location Services prompt and grant, current and nearby identifier visibility, live scanning with the popover closed, and scanning after a physical sleep/wake cycle. The separate test bundle emitted aggregate diagnostics. Live denial and revocation after a grant remain pending. See [authorized live monitoring and wake](macOS-api-findings.md#authorized-live-monitoring-and-wake).

## Simulated transaction tests

The core transaction simulator has eight tests covering association failure, association verification failure, local connectivity failure, restoration success and failure, missing previous networks, retry after failure, cancellation, concurrent requests and manual overrides. It also accepts local-only connections without internet measurements and working local connections when the internet endpoint is unavailable. Candidate validation rejects unknown, excluded, incompatible-use and VPN-blocked networks. These are synthetic state transitions with no host Wi-Fi operations. The full suite contains 52 passing tests on the development toolchain.

For interactive review, open Settings → Advanced → Switching simulator. Run each scenario and expand Transaction steps. Association and local failures should restore Demo Home. Restoration failure should leave the simulated connection disconnected. Endpoint failure should accept Demo Alternative while identifying the unavailable endpoint. Cancel a running simulation and check that its final connection is retained or restored. Each run creates a fresh session, and changing settings sections cancels an in-flight simulation. UI interaction and VoiceOver review remain pending; the SwiftUI integration compiles with the app.

Real association, credential reuse, IP configuration checks, changing permissions and VPN state during an association, and hardware restoration remain unverified. Repeat the transaction matrix with a production connection controller before controlled hardware joins or automatic switching.

## Association readiness

Five additional tests cover observational prerequisites, missing radio/permission/profile information, saved and nearby membership in both directions, exclusion, mismatched network use, VPN uncertainty despite the recommendation override, administration policy, security scope and a changed connection. The complete suite now has 57 passing tests. The app's SwiftUI readiness integration compiles; interactive and accessibility review remain pending.

A temporary signed read-only harness exercised the production provider on this Mac. With identifiers redacted and no nearby saved alternative visible, a synthetic absent candidate produced five explicit blockers, including VPN uncertainty and the initial WPA2-only scope restriction. This verifies the blocked inspection path rather than successful readiness or real association. The normal app was left running throughout. See the [observations](macOS-api-findings.md#open-association-questions).

## Saved credential access experiment

Four additional core tests verify that simulation lacks a provider, unknown/excluded/unsupported profiles never reach a lookup, results pass through without domain fallback, and a pending authorization blocks concurrent requests. The complete suite contains 61 passing tests. A service integration smoke test injected a synthetic probe and verified stale-result suppression, the in-flight guard after invalidation, an explicit subsequent domain request and rejection of even an injected provider in simulation. These tests never read real credentials.

The SwiftUI integration compiles. The user exercised the normal signed app and confirmed successful System keychain access with Mac administrator credentials requested on each lookup. The User keychain reported no matching credential. Denial, cancellation, VoiceOver review and cross-version verification remain pending. Use the separate experiment in Advanced settings, with Developer mode on, according to the [controlled test plan](controlled-association-testing.md#saved-credential-experiment). Check that leaving the pane suppresses any late outcome while monitoring continues, and that returning during a pending lookup cannot start another. Do not treat a successful lookup as proof of successful association or unattended credential access.

## Opt-in credential storage

The complete suite now has 68 passing tests. Seven additional cases cover storage gating, absent providers, concurrency, revocation, compensation and cleanup failures, removal after exclusion/forgetting and exact-byte security-aware identity. An injected storage-service smoke test verified persistent cleanup warnings, in-flight guards, removal and simulation isolation without accessing real credentials.

Run `./scripts/test-keychain-storage.sh` on a logged-in Mac with the pinned Apple Development identity. This opt-in native test writes synthetic credentials in a unique test service, reads them repeatedly, rebuilds and re-signs the helper, verifies persisted values, and removes all fixtures. The development run passed without additional interaction. The test never calls the saved Wi-Fi password lookup or modifies production entries.

The user verified access to a stored credential in the normal signed app after restarting SwitchNET without another administrator-password prompt. OS denial/cancellation, locked-Keychain behavior and other macOS releases remain pending. See [credential storage](credential-storage.md) for manual steps and limitations.

## Local IP status and automatic checks

Twelve additional tests cover local IP classification (routable IPv4, global and unique-local IPv6, link-local, loopback and unspecified addresses, missing addresses and unreadable interfaces), export of the state without addresses, the simulated provider, the automatic-check schedule (off by default, ineligible states, 30-second settling, interval and restart), endpoint validation, the change-only history filter, the automatic flag and archive compatibility, Latency evidence parity with manual checks, and deduplication of continuing recommendations. The complete suite has 80 passing tests.

On December 20, 2026, a scratch probe compiled the production classifier and address reader on the development Mac. The Wi-Fi interface `en0` was classified as configured with IPv4 and IPv6. A tunnel interface and loopback, which only had non-routable addresses, were classified as self-assigned. A nonexistent interface was classified as having no address. The probe printed counts and states only.

The development Mac's live history held about 3.5 hours of measurements at one location: median −41 dBm, 5th percentile −46 dBm, and fewer than 0.3% of samples below the −67 dBm weak threshold. This is insufficient for threshold calibration. The same history showed one continuing recommendation logged 24 times as its signal margin varied by 1–2 dB, which led to the deduplication fix.

## Scan-aware recommendations, live check

On December 20, 2026 at 21:21, after the recommendation fix, the user walked from beside the main router to the front of the house while connected to the router's 5 GHz network. The link fell from about −44 dBm at 1200 Mbps to −83 dBm at 51 Mbps. SwitchNET started evaluating the extender's 5 GHz network within about 10 seconds and recommended it 13 seconds later, on prior link rates whose recorded signal matched the current scan. The user confirmed it was the right network and switched to it from the menu bar; the switch succeeded. Beside the router on its 2.4 GHz network (−32 dBm, 172 Mbps), SwitchNET did not recommend the router's 5 GHz network (−47 dBm, about 710 Mbps on record): a healthy link only considered candidates within 10 dB of its signal. Higher-band candidates now get 15 dB more. After that fix, the check still never finished: on a strong link SwitchNET scanned every 60 seconds but discarded scan results after 20, so each first sighting expired before the second. It now scans every 10 seconds while checking a candidate and keeps results until the next regular scan. With that build, at 22:18–22:20, SwitchNET recommended the router's 5 GHz network 13 seconds after it started checking, both from the extender's 5 GHz network and from the router's 2.4 GHz network, and the user switched to it from the menu bar. The user confirmed the reverse walk: back near the router, SwitchNET recommended the router's 5 GHz network over the weakened extender. A location without matching history could not be tested at this site and remains unchecked.

## Automatic switching, first live run

On December 21, 2026 at 05:08 the user set the mode to Automatic and connected to the extender's 2.4 GHz network. SwitchNET started checking the router's 5 GHz network 65 seconds later, recommended it 13 seconds after that and switched automatically 4 seconds later, connecting at 05:10:03 using the stored copies. Still unchecked: Stay Connected, pause and resume, the attempt limit, a failed automatic switch with restoration, and a VPN or sleep during a switch.

## Personal hotspot detection

On December 21, 2026 the development Mac was connected to an iPhone Personal Hotspot. macOS reported the Wi-Fi path as expensive and constrained. Of about 30 networks in the scan, only the hotspot carried the Apple vendor element with type 6 (`00:17:F2:06`); other access points carried no Apple element of that type. After the change SwitchNET reported that it was on a personal hotspot with no usable saved Wi-Fi nearby. An Android hotspot, a hotspot in range while on regular Wi-Fi, and leaving a hotspot for home Wi-Fi remain unchecked.

## v1.0.0 release checklist

Run on the development Mac with the current dev build, Manual switching on, and SwitchNET stored copies for every network involved (Settings › Advanced › Per-network credential storage). Read results in the menu bar and Connection History. Each row takes a few minutes; rows can be done on different days.

| # | Check | Steps | Pass |
| --- | --- | --- | --- |
| 1 | Automatic upgrade | Mode Automatic. Connect to a slower saved network near a faster one. | Switches on its own within about 90 seconds, notifies, and History shows *Switched automatically*. **Passed December 21, 2026**, twice. |
| 2 | Stay Connected, healthy link | Mode Stay Connected. Connect to the router's 2.4 GHz network next to the router. | Recommends the 5 GHz network but does not switch. The menu says Stay Connected switches only when the connection is weak. |
| 3 | Stay Connected, weak link | Mode Stay Connected. On the router's network, walk to where its signal falls below −67 dBm and the extender is strong. | Switches to the extender on its own. |
| 4 | Timed pause | Mode Automatic. Pause for 15 minutes, then connect to the slower network. Choose Resume after a few minutes. | No switch while paused; the menu shows the pause and its end time. Switches within about a minute of Resume. |
| 5 | Pause across relaunch | Pause until resumed, quit and reopen SwitchNET. | Badge still shows Paused and no switch happens until Resume. |
| 6 | Failed switch, restoration and limits | Mode Automatic. Remove the faster network's stored copy and store a wrong password with Enter Password…. Connect to the slower network and wait 15 minutes. Afterwards remove the wrong copy and store the right one. | Each attempt fails and rejoins the slower network. Attempts are at least 2 minutes apart (failure cooldown) and stop after 3 in 30 minutes, with the menu naming the limit. |
| 7 | Manual change | Mode Automatic. While on the faster network, choose the slower network in the macOS Wi-Fi menu. | No automatic switch for 5 minutes; the menu says the network was changed outside SwitchNET and when switching resumes. Afterwards SwitchNET may switch back. A Switch button choice holds the same way. |
| 8 | Sleep | Mode Automatic. Sleep the Mac on the slower network for a few minutes, then wake it. | No switch during sleep or the first seconds after wake; normal behavior resumes afterwards. |
| 9 | VPN | Mode Automatic. Turn on a VPN while on the slower network. | No switch while the VPN is on; the menu says switching is unavailable while a VPN is active. Skip if no VPN client is installed. |
| 11 | Hotspot | Mode Automatic. Connect to your phone's hotspot, then come home. | The menu shows *Personal hotspot*. At home SwitchNET switches to saved Wi-Fi within about a minute of the 5-minute hold ending (or recommends it in Monitor Only). Away from saved Wi-Fi, with a weak or no connection, the menu and a notification ask to join the hotspot; Switch joins it and Not now holds it for 30 minutes. It never joins a hotspot without a yes. |
| 10 | Monitor Only | Mode Monitor Only. Repeat row 1. | Recommends only; never switches. |

Record the date and outcome per row. Verification on macOS 14 and 15 needs additional hosts.

## v0.2.0 release checklist

Rebuild, quit any running SwitchNET and reopen `.build/SwitchNET.app` for live monitoring. Use a pinned Apple Development identity so permissions persist across builds.

| Check | Steps | Pass |
| --- | --- | --- |
| Local IP status | Open Settings → Connectivity → Wi-Fi status while connected. | Shows *IP address and router configured* with the expected families. |
| Self-assigned display | `open .build/SwitchNET.app --args --mock '--scenario=Self-assigned address'` | Popover shows the orange warning and History has a local network event. |
| Automatic checks | Enable Automatic checks at 5 minutes with port 443 and `https://example.com`. Leave the app running for 15 minutes. | One gateway and one endpoint event appear, marked *Automatic check*. Repeated identical outcomes add no further events. |
| Settling and VPN | Change networks or toggle your VPN with automatic checks enabled. | No check runs within 30 seconds of the change. Under the default VPN policy, none runs while a VPN is active or uncertain. |
| Local Network denial | Turn off SwitchNET in System Settings → Privacy & Security → Local Network, then run a gateway check. | Reports *macOS blocked local network access* with a hint to allow SwitchNET, not a timeout. Turn access back on afterwards. A first run of a rebuilt build should show the same result while its Local Network prompt is unanswered. |
| Notification click | Enable recommendation notifications and choose Send Test Notification, then click the banner. | Connection History opens. |
| Launch at login | Turn on Launch at login, approve it if asked, log out and back in. | SwitchNET starts once in the menu bar. Turn it off and verify it doesn't start at the next login. |
| Threshold calibration | Use the app for several days, including places where the signal falls below −67 dBm, then export diagnostics. | The exported RSSI distribution and recommendation events support or adjust the −67 dBm weak threshold and 10 dB margin. Recommendations should not appear while the link is healthy. |

Record the macOS version, signing identity and outcome for each row. Verification on macOS 14 and 15 requires additional hosts.

### Results on the development Mac, December 20, 2026

macOS 26.7.1 (25G241), arm64, ad hoc signing. The user reported that the checklist rows passed. The app's own history, read as counts and outcomes only, adds:

- **Settling:** each automatic check ran 27–37 seconds after the preceding wake or network change, never sooner.
- **Automatic checks:** automatic gateway events are marked as automatic. After Local Network access was granted, the gateway refused port 443 in 7–15 ms on every check. No automatic endpoint event is in the history.
- **Gateway timeouts:** the first two automatic checks after the rebuild timed out after 5,071 and 5,227 ms. The ad hoc–signed build never appeared under Privacy & Security › Local Network and later reached the gateway in 100 ms without a prompt, so these timeouts were most likely the gateway not answering soon after a wake or reconnect, not a permission block. Commit 6424046 separately makes real blocks report as blocked instead of timing out.
- **Local Network denial:** not reproducible on this Mac. Neither the ad hoc–signed build nor a build signed with the pinned Apple Development identity appeared under Privacy & Security › Local Network, and macOS showed no prompt. Both reached the gateway (20–100 ms) on their first checks. Without a list entry, access can't be turned off, so a blocked result could not be produced. Why macOS doesn't gate these connections is unconfirmed. The blocked-result handling from commit 6424046 is covered by unit tests only; exercise it on another Mac or with a check that targets a different local host.
- Notification click-through, launch at login, the local IP row and the self-assigned display leave no history trace beyond what is listed and rely on the user's report.
- Threshold calibration is still open: the history holds about six hours of measurements at strong signal.
