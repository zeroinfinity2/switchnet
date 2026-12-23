# Opt-in per-network credential storage

## Use

Open Settings → Passwords during live monitoring. Choose Import from This Mac… in a network's ••• menu and confirm. This reads the System keychain; Developer mode adds the User keychain. The System domain worked in the user's previous retrieval experiment and may request Mac administrator authorization during import. Each network requires its own explicit import. The administrator password is handled by macOS and is never received or stored by SwitchNET.

The import creates an encrypted generic-password item for SwitchNET in the user's default file-based Keychain, normally login. The original macOS Wi-Fi credential remains unchanged. The app never widens the original item's access controls, tries another source domain, joins a network or enables automatic switching. Stored copies are not synchronized to iCloud.

To avoid the administrator dialog, choose Add Password… instead. Copy the password from System Settings › Wi-Fi (… next to the network › Copy Password, confirmed with Touch ID) and paste it. SwitchNET checks only the WPA passphrase format (8–63 printable ASCII characters or 64 hexadecimal digits), stores it like an imported copy and clears the clipboard if it still holds that password. The password passes through the clipboard briefly, and SwitchNET cannot confirm it is correct until a switch; a wrong password appears as a failed switch followed by restoration. The entered bytes are handed to the Keychain worker once and zeroed afterwards; SwiftUI's text field and Foundation may keep transient copies, so secure erasure is not claimed.

Choose Check Saved Password to read and discard only the SwitchNET copy. Repeat this action, then quit and reopen the app and repeat it again. A metadata-only list restores the per-network opt-in state across launches. Verify does not call the CoreWLAN saved-password API. A successful read establishes access to the copy, not successful Wi-Fi association.

Choose Remove Password… and confirm to delete that network's copy. This revokes opt-in storage while preserving the original saved Wi-Fi network and its password. Copies remain listed and removable even if the original profile is forgotten or excluded. To save a changed Wi-Fi password, choose Change Password…, which replaces the copy in one step and keeps the old one if that fails; duplicate imports never overwrite an existing entry. Excluding a network or clearing connection history does not delete its copy.

## Implementation

The core vault protocol returns requests, network identities and sanitized outcomes. It has no password return value. The macOS adapter contains the credential inside a worker autorelease pool and uses `SecItemAdd`, `SecItemCopyMatching` and `SecItemDelete`. Query identity includes the dedicated service `local.switchnet.saved-wifi.v1` and a versioned account containing exact SSID bytes encoded as base64 and the saved security type. Base64 is an encoding, not encryption; these identifiers are Keychain metadata. Only the password payload is stored as secret data. Listing requests attributes rather than passwords.

`SecItem` defaults to the file-based Keychain on macOS. This implementation explicitly selects it because the local Apple Development build has no provisioning profile for data-protection Keychain access groups. New items use the default access controls, which trust the creating app. The app does not configure universal access or modify an existing item's ACL. Stable signing identity and app identifier matter for access across rebuilds. The public download is ad hoc signed, so macOS treats each update as a different app and asks before releasing existing copies. SwitchNET detects this without causing a prompt, marks those networks in Settings → Passwords and holds automatic switching until the user chooses **Allow…** and then **Always Allow**. A Developer ID certificate would remove this step. [Apple macOS Keychain implementations](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains), [default access controls](https://developer.apple.com/documentation/security/secaccesscreate%28_%3A_%3A_%3A%29)

Credential bytes are not returned to SwiftUI, history, diagnostics, settings defaults or OSLog. Transient Foundation values are released after the operation; SwitchNET does not claim secure erasure of runtime memory. A dedicated serial worker queue handles OS interaction and keeps monitoring responsive. Simulation constructs the storage gate without a backend, including when a test attempts to inject one.

Cancellation or leaving the pane revokes an in-progress import's consent. The OS lookup itself cannot be cancelled. The adapter checks revocation before storing and compensates a new insert if revocation occurs during a blocking write. It never compensates an older duplicate. A cleanup failure remains visible for manual removal. A crash between insert and compensation can leave a copy that must be removed explicitly. Previously completed, explicitly approved imports are not revoked by leaving settings.

## Verified and pending

The core suite covers import eligibility, simulation isolation, concurrent requests, consent revocation, cancellation before and during commit, failed compensation, exact-byte identity, security separation and removal after forgetting or excluding a network.

`./scripts/test-keychain-storage.sh` compiles an Apple Development–signed test executable with the app's identifier and uses only synthetic credentials in a unique `local.switchnet.testing.saved-wifi.*` namespace. It verified inserts, duplicate preservation, repeated reads, metadata listing, exact-byte and security identity, reads after rebuilding and re-signing the executable, and isolated removal. It removed all its fixtures. The run completed without further user interaction on the development Mac. It never reads macOS Wi-Fi credentials or touches production storage entries.

An injected app-service smoke test verified the in-flight guard after revocation, a cleanup warning that survives pane invalidation and metadata refresh, removal after excluding a network, and absence of backend calls in simulation.

The user confirmed that the stored credential remained accessible in the normal signed app after restarting SwitchNET, without another administrator-password prompt. This verifies the tested stored copy across an app restart on this Mac. The app did not log the credential or persist the test outcome.

Locked-Keychain behavior, denial/cancellation of macOS dialogs, certificate rotation, other supported macOS versions and accessibility review remain pending. Keychain locks, changed signing identities or modified Keychain settings may prompt again. No permanent authorization guarantee is made. Real association and rollback remain separate unverified steps.
