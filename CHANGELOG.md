# Changelog

## v1.2.1 · 2026-12-23

- Stop returning to a network that didn't work out. If you leave a network within 10 minutes of an automatic switch, SwitchNET doesn't suggest it again for a day unless you choose it yourself.
- Ask about a phone hotspot in a notification at most once every 30 minutes, even if you ignore the question and your signal keeps hovering around weak.
- Never join a hotspot without asking when a pause ends while SwitchNET is looking for networks.
- Wait for Wi-Fi to come back on before quitting, if SwitchNET is restarting it after a failed switch.
- Make Switch buttons work when you're not connected.
- Show in Settings › Passwords when macOS needs your OK before SwitchNET can use a saved password, usually after an update. Automatic switching waits for that instead of getting stuck.
- Keep other programs from loading code into SwitchNET, and ship an optimized build.
- Save connection history every 5 minutes instead of every 30 seconds, to write less to the disk.
- Say plainly that networks that only allow WPA3 aren't supported yet.
- Remove the switching simulator and the saved credential experiment from Developer mode.
- Build with Xcode when it's installed. The Command Line Tools alone can't build the app with the macOS 27 SDK, and Swift 6.4 needed a fix to keep the app's current look.

## v1.2.0 · 2026-12-21

- Show signal strength in the menu as a level meter: a bar that fills from red through orange to green, leaving a short fading trail when the signal drops.

## v1.1.0 · 2026-12-21

- Give passwords their own Settings section that lists every network and whether its password is saved. Change Password… replaces a saved one in a single step.
- Offer Add Password… in the menu next to networks that need one, where the Switch button used to be missing without explanation. After a switch fails because of a wrong password, the menu offers Change Password….
- Rewrite the menu, Settings, notifications and history in everyday words. Signal shows as Strong, Good, Weak or Very weak; dBm, channels, ports and link rates appear in Developer mode.
- Explain failed switches in plain language, with what to do next. The macOS error code is kept in Connection History.
- Move the switching mode and Switch buttons from General to Switching, and rename Connectivity to Connection.
- Rename the optimization profiles Speed, Quick response and Steady signal. Existing choices are kept.
- Open the menu once on first launch to ask for the permission SwitchNET needs.
- Hide routine events in Connection History unless Show technical details is on.
- Open the menu, not Connection History, when a notification is clicked.
- Fix the menu bar showing Wi-Fi as off after a failed scan while connected, and showing the normal icon when Wi-Fi is unavailable.
- Stop calling a connection good while the router isn't giving the Mac an address.
- Fix a click on a hotspot notification closing the menu if it was already open.
- Let a manual switch start without a saved password for the current network. If the switch fails, SwitchNET waits for macOS to reconnect, turns Wi-Fi off and on once if it doesn't, and says so if the Mac ends up on the new network or offline. Automatic switching and hotspot offers still need both passwords.

## v1.0.1 · 2026-12-21

- Strip debug symbols from the release download, which held the build folder's path.
- Recover from a very weak connection in every optimization profile. A usable saved network at least 20 dB stronger now qualifies without history, unless the current link still runs at more than half its estimated speed; Latency and Reliability previously stayed on the weak connection.
- Stop failed readiness checks from using up the 3 automatic attempts. SwitchNET now also probes by name for a weak current network the scan missed, and waits 2 minutes before rechecking the same network.
- Send the "Wi-Fi switched" notification even when SwitchNET hasn't checked notification permission since launch.
- Offer to save passwords only for security types SwitchNET can join (WPA2, WPA/WPA2 and WPA2/WPA3 Personal).
- Move saved passwords to Settings › Networks › Passwords for switching and rewrite the section in plain language: it explains why SwitchNET needs its own copy, leads with Enter Password…, marks networks with a saved password and names the buttons Check Password and Remove Password…. Refresh appears only in Developer mode.
- Send one notification when SwitchNET acts on a recommendation: an automatic switch sends only "Wi-Fi switched", and a hotspot offer sends only its question, without the recommendation alert before it.

## v1.0.0 · 2026-12-21

- Set the app version to 1.0.0; builds previously reported 0.1.0.
- Rebrand the interface as SwitchNET: Network Enhancement Tool. The menu bar and app icon use two opposing arrows; the menu bar still shows Wi-Fi off, a weak signal and sleep.
- Add an About SwitchNET panel (standard macOS About window) with SwitchNET's purpose, credit to zeroinfinity2 and a dedication.
- Open Settings from plain text at the bottom of the menu, "SwitchNET Settings…" (⌘,), as macOS's own menu bar extras do. About and Quit are in the ••• menu.
- Simplify Settings with a Developer mode toggle under Advanced. Threshold tuning, system logging and the association, credential and simulation test tools appear only with it on.
- Recognize personal hotspots. The current connection counts as a hotspot when macOS marks its path expensive; nearby networks count when their beacon carries the vendor element iPhone and Android hotspots advertise (Apple OUI 00:17:F2, type 6). The menu bar labels both.
- Ask before joining a hotspot, in every switching mode. SwitchNET recommends one only when the connection is weak or Wi-Fi is disconnected and no regular saved network is usable; the menu bar and a notification offer Switch or Not now, and Not now holds that hotspot for 30 minutes. The question is sent whenever macOS allows SwitchNET notifications.
- Join from a disconnected Wi-Fi interface after the user approves, as with a hotspot offer. Nothing is restored if such a join fails, and automatic switching still leaves reconnecting regular networks to macOS.
- While on a hotspot, recommend any saved Wi-Fi network with a usable signal (−67 dBm or better) to save cellular data; Automatic and Stay Connected both act on it.
- Add switching modes in Settings › General: Monitor Only (default), Stay Connected and Automatic. Stay Connected switches on its own only when the current connection is weak (below −67 dBm); Automatic also acts on upgrade recommendations. Both use the manual switching join path, need stored copies of both networks, and stop for a VPN, sleep or a switch in progress.
- Limit automatic switching to 3 attempts in 30 minutes, on top of the existing switch and failure cooldowns. A failed switch rejoins the previous network.
- Hold automatic switching for 5 minutes after the network changes outside SwitchNET, whether you chose it in macOS or macOS joined it on its own, and after a Switch button switch. Reconnecting to the same network after a drop or wake does not count.
- Pause automatic switching from the menu bar for 15 minutes, 1 hour, 4 hours or until resumed. The pause survives relaunch.
- Keep the menu bar popover attached to its icon when its contents change size, and close it reliably on a click in another app or on the icon, including after the Pause menu has been open.
- Record mode changes, pauses and automatic switches in Connection History, and send a notification after an automatic switch when notifications are on.

## v0.3.0 · 2026-12-21

- Complete stability checks on strong links. SwitchNET scans every 10 seconds while it checks a candidate, and keeps scan results until the next regular scan. Previously a strong link scanned every 60 seconds while results expired after 20, so a check restarted forever and no recommendation appeared.
- Log each evaluation scan's current link and candidate signal at the info level, without network names.
- Recommend moving from a healthy 2.4 GHz link to the same router's faster 5 or 6 GHz network. A higher-band candidate may now read up to 25 dB below the current signal instead of 10 dB; previously the 5 GHz network's naturally lower signal excluded it.
- Recommendations weigh what the current scan shows. A candidate's band, channel width, Wi-Fi generation and signal give an estimated link rate that can justify leaving a weak connection when it is well above the live rate. Prior link rates count in proportion to how closely the candidate's signal matches the signal they were recorded at. Previously SwitchNET recommended an extender's 2.4 GHz network from fast history recorded near the extender, while the router's own 5 GHz network was much stronger.
- Merge performance history split between a network's negotiated security and its saved profile.
- Wait for a scan in progress before a manual switch instead of refusing it.
- Add Enter Password… to per-network credential storage, so a password copied from System Settings with Touch ID can be stored without the administrator dialog. The clipboard is cleared afterwards if it still holds the password.
- Add opt-in manual switching. With Manual switching on, the menu bar shows a Switch button for a recommended network and for eligible saved nearby networks. A switch reruns readiness, joins once with the SwitchNET stored copy, verifies the connection and local IP, and rejoins the previous network with its stored copy if it fails. Both networks need stored copies. Results appear in the menu bar and History. SwitchNET never switches on its own.
- Identify the current connection by its saved profile when the interface reports the negotiated security, such as WPA2 Personal on a WPA2/WPA3 transition profile. The current network was previously treated as unsaved, absent from scans and as its own alternative. History and per-network evidence recorded before this change keep the old identity.
- Stop reporting a possible VPN for macOS system tunnels that carry only link-local addresses. A tunnel now counts only with a routable address.
- Accept WPA/WPA2 Personal and WPA2/WPA3 Personal transition profiles in the initial association test scope. Readiness and the experiment show each network's saved security type.
- Add a one-shot association experiment in Advanced settings. It joins one chosen saved network after confirmation and a fresh readiness check, using either the macOS saved password or the SwitchNET stored copy. It verifies the connection and local IP, tries the previous network once on failure, never restores over a user's own network choice and records only the outcome in History. Joins use macOS's cached scan results and retry at most twice when macOS reports the interface busy. Readiness probes for a candidate the general scan missed and explains what the scan saw.

## v0.2.0 · 2026-12-20

- Measure the Wi-Fi interface's local IP configuration separately from gateway and internet checks. Settings, the popover and History distinguish a configured address and router, an address without a router, a self-assigned address and no address. Diagnostics export the state and address families only.
- Add opt-in automatic gateway and HTTPS checks at a 5–60 minute interval. They wait 30 seconds after network changes, follow the VPN policy, feed Latency evidence and add history events only when an outcome changes.
- Report a gateway check blocked by macOS Local Network privacy, including a block that arrives while the connection is waiting or a prompt is unanswered, instead of a timeout. Gateway results that need action show a next step.
- Record one history event per continuing recommendation instead of one per signal-margin change.
- Add a Self-assigned address simulation scenario.
- Record user-verified access to a stored credential after an app restart without another administrator-password prompt.
- Add opt-in per-network Keychain copies with explicit import, stored-access verification, individual removal and revocable in-flight consent.
- Verify synthetic Keychain persistence across rebuilds and re-signing with the same identity, duplicate preservation and isolated cleanup.
- Record user-verified System keychain retrieval with repeated administrator authorization and no matching User keychain entry; clarify domain-specific lookup guidance.
- Add an explicitly confirmed saved-credential access experiment with one selected keychain domain, outcome-only reporting and no association or persistent credential storage.
- Add read-only controlled-association readiness checks and a hardware test plan without credential access or real network joins.
- Add an isolated simulated switching transaction with typed failures, restoration outcomes, cancellation and manual override tests as groundwork for controlled association.
- Add an interactive switching simulator in Advanced settings with five scenarios, cancellation and readable transaction steps.
- Add VPN service and tunnel observation with configurable pausing of recommendations and connectivity checks.
- Add simulated active, possible and unknown VPN scenarios with a replaceable VPN provider for transition testing.

- Persist a bounded connection history across live app launches, including signal measurements, route changes, scan failures and wake events.
- Add local diagnostic JSON export, adjustable system logging verbosity and a history reset.
- Add on-demand Wi-Fi gateway TCP and HTTPS endpoint checks with separate history and diagnostic results.
- Retain per-network and per-access-point observations and display evidence-labeled Wi-Fi potential estimates for saved alternatives.
- Add four Monitor Only optimization profiles and use recent performance evidence to qualify and explain recommendations.
- Add saved-network priorities and Local only recommendations that preserve network use during recovery.
- Add opt-in macOS recommendation notifications with a cooldown across launches.

## 0.1.0 · Prototype

- Added a native macOS menu bar app with Monitor Only recommendations, nearby saved networks, Location Services controls and configurable menu bar text.
- Added an Apple Silicon build, a read-only CoreWLAN provider, a deterministic mock provider, a bounded session history and a local settings store.
- Added signal smoothing, candidate stability checks, cooldown policy and automated Swift Testing coverage.
- Implemented the Quick Look popover and sidebar settings, including an optional macOS launch-at-login control.
- Recorded macOS feasibility findings. The live association and permission matrix remains open.
