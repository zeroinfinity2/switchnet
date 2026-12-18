# Roadmap

## v0.1.0 · Monitor Only

Build the native accessory app with current link metrics, optional menu bar text, Location Services handling, known-network scans, simulation, preferences and explainable recommendations. Validate the read-only build on supported macOS versions and use the approved interface concept for the finished UI. The checked-in interface is a functional prototype.

## v0.2.0 · Connectivity and diagnostics

Persistent bounded history, diagnostic export and logging preferences are implemented on `feature/diagnostics`. Next, add opt-in local gateway and internet probes with candidate-independent endpoint failure handling. Measure local IP reachability separately from internet health and support local-only networks. Investigate VPN detection and the behavior when its status is unknown. Add network priority and preference controls and notifications. Verify launch at login across supported macOS releases.

## v0.3.0 · Controlled association

Proceed once saved credential reuse, authorization behavior, and rollback have been verified on representative macOS versions. Add a separate connection controller, an explicit hardware-test opt-in and manual association for approved candidates. Simulate association failure, local IP failure, endpoint failure, user override and rollback. Verify connection and local IP before accepting a switch. Keep BSSID targeting conditional on repeatable hardware evidence.

## v1.0.0 · Automatic switching

Ship Automatic, Monitor Only, Stay Connected and timed or indefinite Paused modes. Make Monitor Only the installation default. Verify recovery, failure cooldown, transitions across sleep, manual changes, VPN behavior and degraded connectivity. Exercise the full policy on supported hardware before enabling automatic association.

## Additional platforms

Reuse the core on Linux and iPhone. A Linux provider can be evaluated against the target distribution's supported network manager. Offer a capability-limited iPhone experience. Apple's public iOS APIs do not support general-purpose scanning and configuration, so macOS feature parity is outside the iPhone plan. [Apple TN3111](https://developer.apple.com/documentation/technotes/tn3111-ios-wifi-api-overview)
