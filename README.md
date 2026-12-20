# SwitchNET

SwitchNET is a native macOS menu bar utility that monitors Wi-Fi and explains when a saved alternative has a sustained signal advantage. The current build runs in **Monitor Only** mode. Its Wi-Fi interface reads current connection information and scans for saved alternatives.

## Build and run

The prototype targets Apple Silicon and macOS 14 or later. Use Swift 6 with a recent macOS SDK. Swift 6.3.3 and the macOS 26.5 SDK were used for the first build.

```sh
./scripts/test.sh
./scripts/build-app.sh
open .build/SwitchNET.app --args --mock
```

Click the SwitchNET icon in the menu bar. The default simulation starts at −74 dBm with a stable −56 dBm alternative. The recommendation appears after fresh scans span at least 10 seconds. Settings and History open separate windows. Simulator settings have their own preferences domain.

Open **Settings → Advanced → Switching simulator** to run a fictional transaction. Choose a successful switch, association failure, local connectivity failure, unavailable internet endpoint or failed restoration. Expand **Transaction steps** to inspect the result. Each run starts fresh with Demo Home and Demo Alternative. The simulator is available during live monitoring too and operates independently of your Wi-Fi connection, history and saved preferences.

During live monitoring, **Advanced → Controlled association readiness** checks a saved alternative and the current network without reading passwords or changing the connection. Results expire after 30 seconds. Passing these observations does not verify credential reuse or enable switching. See the [controlled test plan](docs/controlled-association-testing.md).

**Advanced → Saved credential access experiment** provides a separate, optional lookup for one saved personal network. Select the network and User or System keychain, choose **Check Saved Credential Access…**, then confirm. macOS may request authorization. The password is briefly read on a worker queue and discarded without display, persistence or logging. Only the outcome appears in the window. No network association or fallback lookup is performed. This experiment is unavailable in simulation.

**Advanced → Per-network credential storage** lets you opt in by importing one saved Wi-Fi password into a separate encrypted SwitchNET Keychain entry. Confirm the import and any macOS authorization, then use **Verify Stored Access** to test the copy without another System Wi-Fi credential lookup. Copies survive app restarts and can be removed individually, including after forgetting a network. See [storage and testing details](docs/credential-storage.md). Switching remains disabled.

Quit SwitchNET before relaunching in a different mode or rebuilding the bundle. Launch with `open .build/SwitchNET.app` for live monitoring. Use **Allow Wi-Fi Identification** in the popover to request Location Services. Before authorization, the app can display available link metrics and Wi-Fi route state.

### Keep Wi-Fi identification across builds

The local build uses ad hoc signing by default. For a stable identity across rebuilds, use a consistent Apple Development certificate and keep the SwitchNET bundle identifier. A free Apple Account can create the certificate through its Personal Team in Xcode. Open **Xcode → Settings → Accounts**, sign in, select the team, then choose **Manage Certificates → + → Apple Development**. [Apple's certificate setup guide](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates)

Find the certificate fingerprint and pin it for this checkout:

```sh
security find-identity -v -p codesigning
git config --local switchnet.signingIdentity "<Apple Development certificate fingerprint>"
./scripts/build-app.sh
```

Grant Location Services from the signed app once. To override the checkout's identity for one build, set `SWITCHNET_SIGN_IDENTITY`. If you replace the certificate, update the checkout's setting before rebuilding.

## History and diagnostics

Live monitoring keeps the most recent 2,160 signal measurements and 300 events on this Mac. Open **History** in the popover to view the chart and events across launches. **Settings → Advanced** contains the history reset and system logging controls. Simulation keeps its history in memory.

Use **Export Diagnostics** in History or Advanced to save signal measurements and event categories as JSON. The export omits network names, access point identifiers and local event descriptions. Local history can show the names of networks you connected to.

## Connectivity checks

**Settings → Connectivity → VPN** shows a detected VPN service, a possible tunnel, no VPN detected, or unknown status. SwitchNET checks public service status and interface observations at its normal sampling interval. macOS may create tunnel interfaces for other services, so **Possible VPN** can appear while your VPN app is disconnected.

The default **Pause recommendations** holds recommendations, alerts and active connectivity checks when VPN status is active or uncertain. **Continue recommendations** allows them explicitly. Gateway checks require a Wi-Fi path and HTTPS checks use the system route. Current-link observations continue in both settings. A VPN transition clears candidate stability evidence and cancels outstanding connectivity checks.

**Settings → Connectivity → Wi-Fi status** shows the Wi-Fi interface's local IP configuration: an address and router, an address without a router, a self-assigned address only, or no address. SwitchNET reads interface addresses passively at each sample and sends no traffic for this. A self-assigned or missing address also appears in the popover and History. It indicates a local problem, such as DHCP failure, independent of internet checks. Diagnostics export the state and address families, never the addresses.

Open **Settings → Connectivity** to test the Wi-Fi gateway on TCP port 443 or 80, or enter an HTTPS URL to send one HEAD request over the system route. A refused TCP port may be closed on a working gateway. An endpoint response or timeout applies to that endpoint. These checks run on demand and their results appear in History. Diagnostic exports include the results and durations and omit the gateway address and endpoint URL.

**Automatic checks** in the same pane are off by default. When enabled, SwitchNET checks the gateway and, if you enter one, an HTTPS endpoint every 5, 15, 30 or 60 minutes while Wi-Fi is connected. Checks wait 30 seconds after a network change, wake or VPN transition, and follow the VPN setting. Their gateway timings supply evidence for the Latency profile. To keep the bounded history useful, an automatic check adds a History event only when its outcome changes.

## Performance estimates

**Settings → Networks** shows estimated Wi-Fi potential for nearby saved alternatives. It labels scan RSSI, advertised capabilities and previously observed PHY rates separately. SwitchNET collects performance profiles during normal use and retains them locally until cleared with connection history.

Choose **Balanced**, **Bandwidth**, **Latency** or **Reliability** in **Settings → Switching**. Recommendations use evidence of a performance advantage that lasts over multiple scans. Bandwidth uses PHY link-rate history as a proxy. Latency compares successful TCP gateway checks on the same port. Reliability uses historical signal-to-noise stability. Measured internet throughput, round-trip latency and packet loss remain unavailable in this build.

In **Settings → Networks**, expand a saved network to set its priority, mark it **Local only**, or exclude it. Priority favors a network when qualified alternatives have comparable performance. Recommendations stay within the current connection’s use. During recovery, SwitchNET uses the last identified connection in the current run, or **General use** if there is no such connection.

To receive an alert for a new recommendation, enable **Recommendation notifications** under **Settings → General** and approve macOS notifications when asked. SwitchNET limits alerts to one every 30 minutes across launches. The notification omits network names. Click it to open Connection History.

Use **Send Test Notification** in General to check delivery. The test uses its own notification and leaves the recommendation cooldown intact. You can also launch a closed app with `open .build/SwitchNET.app --args --test-notification` to send a test and open Settings.

## Project notes

- [Roadmap](ROADMAP.md)
- [Architecture](ARCHITECTURE.md)
- [Switching specification](docs/switching-specification.md)
- [Changelog](CHANGELOG.md)
- [macOS API feasibility](docs/macOS-api-findings.md)
- [Testing](docs/testing.md)
