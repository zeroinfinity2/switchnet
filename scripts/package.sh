#!/bin/bash
# Builds .build/SwitchNET-<version>.dmg: the signed app beside an Applications link, for drag-to-install.
set -euo pipefail
cd "$(dirname "$0")/.."
# Ad hoc signing: a development certificate would embed its owner's email in a public download, and without a
# paid Developer ID, Gatekeeper treats both the same. shortcut: unnotarized, upgrade with Developer ID + notarytool.
SWITCHNET_SIGN_IDENTITY=- ./scripts/build-app.sh >/dev/null
# Debug symbols hold the builder's home folder path. Strip them, sign again and refuse to package if any remain.
binary=.build/SwitchNET.app/Contents/MacOS/SwitchNET
strip -S "$binary"
codesign --force --options runtime --entitlements App/SwitchNET.entitlements --sign - .build/SwitchNET.app
if LC_ALL=C grep -aqF "$HOME" "$binary"; then echo "error: $binary contains $HOME" >&2; exit 1; fi
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' App/Info.plist)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto .build/SwitchNET.app "$stage/SwitchNET.app"
ln -s /Applications "$stage/Applications"
dmg=".build/SwitchNET-$version.dmg"
rm -f "$dmg"
hdiutil create -quiet -volname "SwitchNET $version" -srcfolder "$stage" -format UDZO -fs HFS+ "$dmg"
shasum -a 256 "$dmg"
