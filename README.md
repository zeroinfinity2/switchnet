# SwitchNET

**SwitchNET: Network Enhancement Tool** is a macOS menu bar app that keeps your Mac on the best Wi-Fi network it knows. It watches your connection, compares the saved networks around you, and recommends, asks or switches, as you choose.

- Explains every recommendation: signal, link speed and history, not signal strength alone.
- Three modes: **Monitor Only** (default), **Stay Connected** and **Automatic**.
- Recognizes iPhone and Android personal hotspots and always asks before joining one.
- Keeps everything on your Mac. No accounts, analytics or network traffic beyond optional checks you turn on.

Requires macOS 14 or later on an Apple Silicon Mac.

## Download and install

1. Download the **SwitchNET** disk image (.dmg) from the [latest release](https://github.com/zeroinfinity2/switchnet/releases/latest).
2. Open it and drag **SwitchNET** onto **Applications**.
3. Open SwitchNET from Applications. macOS blocks it the first time because it isn't notarized by Apple. Open **System Settings › Privacy & Security**, scroll down and choose **Open Anyway** next to SwitchNET, then confirm. This is needed once for each version you install.
4. SwitchNET opens its menu from the arrows in the menu bar. Choose **Allow Access…**. macOS requires Location Services for apps to read Wi-Fi network names; SwitchNET does not use your location.

To update, quit SwitchNET and drag the new version over the old one. Because releases are not notarized, macOS may treat an update as a new app: choose **Open Anyway** again, and allow Location Services and Keychain access again if asked. Your settings, history and saved passwords stay.

## Build from source

You need Swift 6 and a recent macOS SDK (Xcode or the Command Line Tools).

```sh
git clone https://github.com/zeroinfinity2/switchnet.git
cd switchnet
./scripts/test.sh
./scripts/build-app.sh
ditto .build/SwitchNET.app /Applications/SwitchNET.app
```

`./scripts/package.sh` builds the release disk image. To try the app without touching Wi-Fi, run `open .build/SwitchNET.app --args --mock`.

## Use

Click the arrows in the menu bar. The menu shows the current connection, what SwitchNET suggests and your other networks nearby. **SwitchNET Settings…** (⌘,) is at the bottom; About and Quit are in the ••• menu.

Choose what happens when a better network is nearby in **Settings › Switching**:

- **Monitor Only** (default) recommends networks and never switches.
- **Stay Connected** switches on its own only when the connection turns weak, or to leave a personal hotspot for saved Wi-Fi.
- **Automatic** also switches when another saved network is clearly faster.

Turn on **Show Switch buttons in the menu** in the same place to switch with one click. Switching to a network needs a SwitchNET copy of its password, because macOS does not share its saved Wi-Fi passwords with apps. Automatic switching also needs a copy for the current network, so it can go back if a switch fails. For a manual switch without that copy, macOS does the reconnecting, which can take up to a minute. Add passwords in **Settings › Passwords**, or choose **Add Password…** next to a network in the menu. You can copy a password from System Settings with Touch ID, or choose **Import from This Mac…** in the network's ••• menu. See [credential storage](docs/credential-storage.md).

Automatic switching is limited to 3 attempts in 30 minutes, waits 5 minutes after you change networks yourself and can be paused from the menu. A failed switch rejoins the previous network. SwitchNET recognizes personal hotspots and asks before joining one, in every mode. If your phone has stopped broadcasting, **Open Wi-Fi Settings** in the menu lets macOS wake it.

**Developer mode** in Settings › Advanced shows signal measurements in dBm, link details, port and website checks, threshold tuning, system logging and the test tools: the switching simulator, association readiness, the one-shot association experiment and the saved credential access experiment. See the [controlled test plan](docs/controlled-association-testing.md).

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

Live monitoring keeps the most recent 2,160 signal measurements and 300 events on this Mac. Open **History** in the popover to view the chart and events across launches. It lists connections, switches and problems; **Show technical details** adds routine events. **Settings → Advanced** contains the history reset; system logging appears there with Developer mode on. Simulation keeps its history in memory.

Use **Export Diagnostics** in History or Advanced to save signal measurements and event categories as JSON. The export omits network names, access point identifiers and local event descriptions. Local history can show the names of networks you connected to.

## Connectivity checks

**Settings → Connection → VPN** shows a detected VPN service, a possible tunnel, no VPN detected, or unknown status. SwitchNET checks public service status and interface observations at its normal sampling interval. macOS may create tunnel interfaces for other services, so **Possible VPN** can appear while your VPN app is disconnected.

The default **Pause recommendations** holds recommendations, alerts and active connectivity checks when VPN status is active or uncertain. **Keep recommending** allows them explicitly; SwitchNET still never changes networks while a VPN is on. Gateway checks require a Wi-Fi path and HTTPS checks use the system route. Current-link observations continue in both settings. A VPN transition clears candidate stability evidence and cancels outstanding connectivity checks.

**Settings → Connection → Right now** shows whether the connection is working. With Developer mode on, it shows the Wi-Fi interface's local IP configuration: an address and router, an address without a router, a self-assigned address only, or no address. SwitchNET reads interface addresses passively at each sample and sends no traffic for this. A self-assigned or missing address also appears in the popover and History. It indicates a local problem, such as DHCP failure, independent of internet checks. Diagnostics export the state and address families, never the addresses.

Choose **Check Now** in **Settings → Connection** to see whether your router responds. With Developer mode on, you can choose TCP port 443 or 80, or enter an HTTPS URL to send one HEAD request over the system route. A refused TCP port may be closed on a working gateway. An endpoint response or timeout applies to that endpoint. These checks run on demand and their results appear in History. Diagnostic exports include the results and durations and omit the gateway address and endpoint URL.

**Check my connection regularly** in the same pane is off by default. When enabled, SwitchNET checks the gateway and, if you enter one, an HTTPS endpoint every 5, 15, 30 or 60 minutes while Wi-Fi is connected. Checks wait 30 seconds after a network change, wake or VPN transition, and follow the VPN setting. Their gateway timings supply evidence for the Quick response preference. To keep the bounded history useful, an automatic check adds a History event only when its outcome changes.

## Performance estimates

**Settings → Networks** shows the signal and expected speed of your other networks nearby. With Developer mode on, it labels scan RSSI, advertised capabilities and previously observed PHY rates separately. SwitchNET collects performance profiles during normal use and retains them locally until cleared with connection history.

Choose **Balanced**, **Speed**, **Quick response** or **Steady signal** under **What matters most to you** in **Settings → Switching**. Recommendations use evidence of a performance advantage that lasts over multiple scans. Speed uses PHY link-rate history as a proxy. Quick response compares successful TCP gateway checks on the same port. Steady signal uses historical signal-to-noise stability. Measured internet throughput, round-trip latency and packet loss remain unavailable in this build.

In **Settings → Networks**, expand a saved network to set its priority, mark it **Local only**, or exclude it. Priority favors a network when qualified alternatives have comparable performance. Recommendations stay within the current connection’s use. During recovery, SwitchNET uses the last identified connection in the current run, or **General use** if there is no such connection.

To receive an alert for a new recommendation, turn on **Notify me about better networks and switches** under **Settings → General** and approve macOS notifications when asked. SwitchNET limits alerts to one every 30 minutes across launches. The notification omits network names. Click it to open the menu.

Use **Send Test Notification** in General to check delivery. The test uses its own notification and leaves the recommendation cooldown intact. You can also launch a closed app with `open .build/SwitchNET.app --args --test-notification` to send a test and open Settings.

## Credits

Created by zeroinfinity2. Dedicated to Meghan, my moon and stars.

Released under the [MIT License](LICENSE).

## Project notes

- [Roadmap](ROADMAP.md)
- [Architecture](ARCHITECTURE.md)
- [Switching specification](docs/switching-specification.md)
- [Changelog](CHANGELOG.md)
- [macOS API feasibility](docs/macOS-api-findings.md)
- [Testing](docs/testing.md)
