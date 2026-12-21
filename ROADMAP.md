# Roadmap

## v0.1.0 · Monitor Only

Build the native accessory app with current link metrics, optional menu bar text, Location Services handling, known-network scans, simulation, preferences and explainable recommendations. Validate the read-only build on supported macOS versions and use the approved interface concept for the finished UI. The checked-in interface is a functional prototype.

## v0.2.0 · Connectivity and diagnostics

Code complete and validated on macOS 26. Persistent bounded history, diagnostic export, logging preferences, on-demand and opt-in automatic gateway and HTTPS checks, and passive local IP configuration status are implemented. Local IP status is measured separately from internet checks. Monitor Only collects per-SSID and per-BSSID link observations, displays evidence-labeled estimates and uses four optimization profiles, saved-network priorities and local-only designations for recommendations. Opt-in recommendation notifications and launch at login are implemented.

Validated on the development Mac (macOS 26.7.1) on December 20, 2026. The user reported that the [v0.2.0 checklist](docs/testing.md#v020-release-checklist) passed, and the app's history supports the settling and automatic check rows. The Local Network denial row could not be reproduced there: macOS never listed or prompted for SwitchNET, so blocked results are covered by unit tests only. Still open: threshold calibration, which needs several days of history that includes weak-signal locations (about six hours at strong signal so far), and verification on macOS 14 and 15, which needs additional hosts.

## v0.3.0 · Controlled association

VPN-aware recommendation behavior is implemented in Monitor Only. Validate detection with the VPN clients used on the test Macs before wiring this policy into association.

A standalone simulated transaction now covers candidate validation, association verification, local connectivity, internet status, cancellation, user override and restoration failures. It has no host Wi-Fi access and is separate from the app's Monitor Only flow.

Advanced settings exposes five synthetic transaction scenarios for interactive review, including restoration failure and accepting local connectivity when an internet endpoint is unavailable. Hardware association is still unavailable.

A read-only readiness check and [controlled hardware test plan](docs/controlled-association-testing.md) are implemented. The first plan is scoped to explicit WPA2 Personal profiles, no detected VPN and no administrator-required association. Credential reuse and actual authorization behavior are still open.

A separate confirmed credential-access experiment is available for a selected saved personal network and keychain domain. It discards the credential and exposes only the lookup outcome. Simulations cannot reach the real credential provider. The user verified System keychain retrieval with administrator authorization on each lookup; the User keychain had no matching entry. Prompt-free credential reuse is unresolved and the current path is not verified for unattended switching. Association reuse still requires hardware testing.

Opt-in, per-network SwitchNET Keychain copies are implemented with explicit import, verification and removal. Synthetic credentials remained readable after rebuilding and re-signing with the same identity, without further interaction. The user confirmed that a stored credential remained accessible after restarting the normal app without another administrator prompt. Keychain locks and authorization failures still need interactive validation. See [credential storage](docs/credential-storage.md). Association integration remains gated on the hardware evidence below.

The one-shot association experiment from the hardware test plan is implemented: an explicitly confirmed, foreground join of one approved candidate with readiness recheck, local IP verification, a single restoration attempt and no automatic retries. On December 20, 2026 it joined a WPA2/WPA3 candidate from a WPA/WPA2 network on the development Mac using the SwitchNET stored copy, after three runs failed with EBUSY when joining straight after a scan. A no-password join failed with error -3900 and SwitchNET restored the previous network with its stored copy, so association requires the opt-in stored copy. Manual override, repeatability and a pair on different routers still need hardware runs.

Opt-in manual switching from the menu bar is implemented on the same join path, for networks with SwitchNET stored copies. It needs hardware validation, including repeat runs.

Proceed to hardware integration once saved credential reuse, authorization behavior, and rollback have been verified on representative macOS versions. Add a separate connection controller, an explicit hardware-test opt-in and manual association for approved candidates. Replace synthetic transaction outcomes with verified provider results and repeat the failure matrix against that controller. Verify connection and local IP before accepting a switch. Keep BSSID targeting conditional on repeatable hardware evidence.

## v1.0.0 · Automatic switching

Ship Automatic, Monitor Only, Stay Connected and timed or indefinite Paused modes. Make Monitor Only the installation default. Verify recovery, failure cooldown, transitions across sleep, manual changes, VPN behavior and degraded connectivity. Before enabling automatic association, implement and validate the [performance-aware switching specification](docs/switching-specification.md), including all four optimization profiles, on supported hardware.

## Additional platforms

Reuse the core on Linux and iPhone. A Linux provider can be evaluated against the target distribution's supported network manager. Offer a capability-limited iPhone experience. Apple's public iOS APIs do not support general-purpose scanning and configuration, so macOS feature parity is outside the iPhone plan. [Apple TN3111](https://developer.apple.com/documentation/technotes/tn3111-ios-wifi-api-overview)
