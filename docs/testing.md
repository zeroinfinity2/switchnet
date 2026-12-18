# Testing

Run `./scripts/test.sh` from the checkout. It exposes the Swift Testing framework on the standalone Command Line Tools installation and keeps package caches local. The suite runs entirely against synthetic data.

## Verified

On macOS 26.7.1 with Swift 6.3.3, 15 Swift Testing cases passed. Coverage includes sustained improvement, marginal and fluctuating RSSI, a healthy link, smoothing, lost connection, the successful-switch and failed-candidate policy windows, excluded and unknown candidates, a detected manual change, Wi-Fi disabled, denied or redacted identifiers, stale observations, sleep invalidation and deterministic simulation. The sleep test exercises invalidation of recommendation evidence. A physical sleep/wake cycle remains pending.

The packaged application built, passed `plutil` and strict local code-signature verification, and launched as a simulated accessory process. The deployment load command specifies macOS 14.0. OS tests on macOS 14 and 15 remain pending.

## Simulated app

```sh
./scripts/build-app.sh
open .build/SwitchNET.app --args --mock '--scenario=Fluctuating candidate'
```

Other scenario values are `Stronger candidate`, `Healthy connection`, `Disconnected`, `Wi-Fi off`, `No saved networks` and `Identifiers unavailable`. Repeat with the default scenario and observe the status, signal history and eventual recommendation. Quit before changing scenarios.

## Live read-only probe

```sh
swift -module-cache-path .build/probe-modules scripts/corewlan-probe.swift
```

Run from a logged-in session with access to Wi-Fi hardware. The probe prints only aggregate counts, radio measurements and API error domain/code. See the [observed results](macOS-api-findings.md).

Use a signed bundle to test the permission prompt, denial, grant and revocation. Verify whether identifiers are available when the popover is closed and after sleep/wake. Check that a denied grant leaves link metrics readable when CoreWLAN exposes them and that recommendations wait for sufficient identity data.

## Pending transaction tests

Candidate association failure, result verification, poor local connectivity, unavailable internet endpoints, local-only acceptance and rollback require an association controller. The current failure test covers policy cooldown only. Test the full transaction with a simulated connection controller before any controlled hardware joins.
