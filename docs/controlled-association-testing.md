# Controlled association test plan

## Current boundary

The app can inspect prerequisites, simulate transactions and run the one-shot association experiment below on explicit confirmation. It never joins a network automatically. Passing the readiness check establishes observational prerequisites only. System keychain retrieval has been user-verified with administrator authorization on each lookup. Prompt-free access, association authorization, IP verification and restoration remain unverified.

The separate Saved credential access experiment tests one prerequisite on explicit user action. It is not part of Check Readiness and is never triggered by monitoring. The user reported successful System keychain retrieval with repeated administrator authorization and no matching User keychain credential. This is a domain-specific result, not an authorization failure in the User keychain. Other profiles, denial, cancellation and supported OS versions still need validation.

Open Settings → Advanced → Controlled association readiness during live monitoring. Select a saved alternative and choose Check Readiness. The check performs a fresh scan on the provider's serial queue, reads administration policy, compares the current identity and BSSID before and after scanning, and observes VPN status before and after inspection. Results are discarded after permission, policy, sleep, connection or VPN changes observed by the app and expire after 30 seconds. Scans already in progress cannot be cancelled through CoreWLAN; cancelled checks discard their results.

This initial plan requires the previous and candidate networks to be saved, nearby, not excluded and assigned the same network use. Both must have WPA2 Personal, WPA/WPA2 Personal or WPA2/WPA3 Personal transition profiles. macOS 26 saves most personal networks as transition profiles, the development Mac's current network is WPA/WPA2, and all three take the same passphrase. Other security types, including generic Personal profile families, need separate verification. Administrator-required association and VPN activity or uncertainty require a separate test plan. The recommendation setting to continue under a VPN does not relax this initial hardware-test gate. A false administrator-policy flag does not guarantee that association or credential access will be prompt-free.

## Public API findings

Apple documents `associate(to:password:)` as synchronous and requiring a passphrase for WEP, WPA Personal and WPA2 Personal. It may require administrator authorization. A nullable password parameter is insufficient evidence of automatic saved-password reuse. [Association API](https://developer.apple.com/documentation/corewlan/cwinterface/associate%28to%3Apassword%3A%29)

`CWKeychainFindWiFiPassword` is a public lookup by SSID and keychain domain. Its documented availability starts at macOS 10.9. The existence of this API does not establish the app's access to a particular credential. No credential lookup is included in readiness inspection. Any future controlled lookup must respect macOS authorization, retain secrets only as needed for association, and omit them from history, diagnostics and error messages. Do not fall back to shell password extraction or private APIs. [Credential lookup](https://developer.apple.com/documentation/corewlan/cwkeychainfindwifipassword%28_%3A_%3A_%3A%29)

`requireAdministratorForAssociation` describes the configuration's administrator-password requirement. Readiness reports an unknown value separately from false. [Administration policy](https://developer.apple.com/documentation/corewlan/cwconfiguration/requireadministratorforassociation)

## Hardware run prerequisites

### Opt-in stored copy

Use Settings → Networks → Passwords for switching to import one approved saved personal network from the selected domain. Confirm persistence and any macOS authorization, then Verify Stored Access twice. Quit and relaunch the signed app and verify again. Remove the copy and confirm it disappears while the original saved Wi-Fi profile remains. Keychain locks, a changed app identity and OS policy can still require interaction. The stored copy is separate from the read-and-discard experiment below and does not enable association. See [credential storage](credential-storage.md) for synthetic test results, cancellation behavior and remaining checks.

### Saved credential experiment

During live monitoring, open Advanced → Saved credential access experiment. Choose a saved personal-network profile and an explicit User or System keychain domain, then choose Check Saved Credential Access… and confirm. The public `CWKeychainFindWiFiPassword` lookup may request macOS authorization. SwitchNET rechecks profile membership and personal-security classification before lookup. Generic Personal, WPA/WPA2 mixed and WPA3 personal-family profiles are eligible for this credential-only experiment; this does not broaden the initial association plan's WPA2-only scope.

Only a status category and credential-presence flag leave the worker's autorelease pool. The returned password is released without display or persistence. This is not a guarantee that the OS or runtime securely erases its memory. Outcome reporting distinguishes readable, not found, denied, cancelled, interaction unavailable, a successful lookup with no returned credential, and a numeric OSStatus failure. The result stays in the settings session and is not added to history or diagnostic export. No other domain is tried automatically. A readable credential does not verify association or prompt-free access on a later request.

Respond to any OS authorization dialog to finish the lookup. The API exposes no cancellation for a blocking request; SwitchNET keeps its in-flight guard until return. Leaving the pane or observed settings, permission, profile or sleep changes invalidate the result without starting another lookup. The lookup uses its own serial queue so monitoring can continue. Simulation has no real credential provider. There is no launch argument or background trigger for this experiment.

Record the OS, selected domain, profile security type, outcome and whether macOS requested permission. Do not record the password. Denial and cancellation must be tested through the normal OS prompt, without attempting another access path. The next association step still needs the approved network pair and interruption plan below.

### One-shot association experiment

Before implementing or running a join experiment, record the exact test Mac, OS version, app signature, security types and permission state. The user must approve the chosen previous and candidate network and the possibility of an interruption. Arrange alternate connectivity and a manual recovery method in macOS Wi-Fi settings. Confirm that both networks are authorized for testing. Keep automatic switching disabled.

The harness is implemented at Settings → Advanced → One-shot association experiment.

First hardware run, December 20, 2026, macOS 26.7.1, Apple Development signing, WPA/WPA2 Personal previous network, *macOS saved password*: readiness passed, then the join call returned NSPOSIXErrorDomain 16 (EBUSY) and the previous connection was kept. The call came right after a fresh scan. This led to the bounded busy retry below. A second run with the retry got EBUSY on all three calls, so the error does not come from a briefly busy interface. One plausible explanation is that macOS 26 rejects a join with no password: Apple's header says association may need administrator authorization, and a public proof of concept states that the public API needs the password in-process. This is unconfirmed. SwitchNET does not use private APIs. A third run with *SwitchNET stored copy*, after importing copies for both networks, also got EBUSY, so a missing password is not the cause. Each call had scanned for the candidate immediately before joining. The controller now uses macOS's cached results from the readiness scan and pauses 2 seconds after any fresh scan. A fourth run at 20:32 with *SwitchNET stored copy*, after a fresh readiness check, joined the candidate and verified its local IP configuration. macOS showed no prompt. The step list showed no busy retries; the join call returned after 601 ms, the candidate was confirmed with its access point, and the local IP check reported an IPv4 address and router. The pair was the 2.4 GHz and 5 GHz networks of the same range extender. History shows the Wi-Fi route unavailable for about 6 seconds during the switch. This is consistent with the scan-then-join timing causing EBUSY, from one run. Afterwards, connected on 5 GHz, two of three readiness checks reported the 2.4 GHz candidate absent although a general scan saw 28 networks; the third passed. Readiness now probes for a missing candidate by name before reporting it absent, and explains what the scan saw. The next run, from 5 GHz to the 2.4 GHz candidate with *macOS saved password*, passed readiness with the targeted probe. The join call returned `com.apple.wifi.apple80211API.error` -3900 after 688 ms, so the public API did not reuse the macOS-managed credential for this WPA/WPA2 profile. The link dropped, and SwitchNET rejoined the 5 GHz network with its stored copy in 836 ms and confirmed the reconnection. This is the first verified restoration after a failed candidate. Association therefore needs the SwitchNET stored copy on this Mac. Still to record: manual override, repeatability and a pair on different routers.

- Choose a candidate and a credential: *macOS saved password* passes no password to `associate(to:password:)` to test saved-credential reuse; *SwitchNET stored copy* reads the opt-in Keychain copy on the association worker, where it stays.
- Join Candidate… asks for confirmation, then reruns the readiness check. Any readiness issue stops the run before association.
- Monitoring pauses during the run. A fresh scan picks the strongest access point for the candidate.
- After the join call returns, SwitchNET waits up to 15 seconds for the candidate and up to 20 seconds for a configured local IP and router.
- If the join, confirmation or local IP check fails, it tries the previous network once, using the stored copy if one exists for it and the macOS saved password otherwise.
- It stops without restoring when the connection moves to a third network, and after sleep, permission, VPN or monitoring changes. Stop takes effect only after a blocking macOS call returns.
- If macOS reports the interface busy (POSIX error 16, EBUSY), SwitchNET waits 2 seconds and then 4 seconds and calls again, at most twice, and records each retry. Other errors are not retried.
- The step list stays in the settings session. History records one event with the outcome, without network names or credentials.

Original requirements: build a one-shot foreground harness with explicit target selection and a separate confirmation before association. It must revalidate the saved pair, current identity, policy, permissions and VPN state immediately before joining. Use public APIs on a serial worker queue. Avoid an explicit disassociation step. Confirm how cancellation works when CoreWLAN is already blocking, and prevent late completions from overriding a manual network change. Do not assume a task cancellation stops an OS association call.

## Required evidence

| Case | Record |
| --- | --- |
| Saved credential reuse | Whether association can reuse macOS-managed credentials, which public API was used, and whether macOS requested authorization. Never record the credential. |
| Association authorization | Administrator policy, prompts actually observed, and error domain/code on denial. |
| Successful association | Requested SSID/security, actual SSID/security and BSSID, matching Wi-Fi interface IP configuration and local route. Keep identifiers local. |
| Local health | Local IP and route checks separately from optional gateway service and HTTPS results. A closed TCP port does not establish local network failure. |
| Endpoint unavailable | A working local connection remains acceptable when one remote endpoint fails. Do not manufacture a host outage to test this case. |
| Restoration | Try the approved previous network after candidate association or local validation failure, then verify restoration. Report failure explicitly and provide the manual recovery path. |
| Manual override | Stop further transaction actions if the user changes networks. Do not restore over the user's choice. |
| Sleep, permissions or VPN change | Invalidate the operation, reconcile actual interface state, and avoid unattended retries. |
| BSSID selection | Compare requested and observed BSSID on an approved same-SSID AP pair and observe roaming. No reliability claim until repeated. |

Repeat on macOS 14 and each supported later release using appropriate hardware. Only wire the verified controller into manual app controls after reviewing this evidence. Automatic switching requires a separate milestone and validation.
