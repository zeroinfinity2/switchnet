#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

signing_identity="${SWITCHNET_SIGN_IDENTITY:-}"
if [[ -z "$signing_identity" ]]; then
    signing_identity="$(git config --local --get switchnet.signingIdentity 2>/dev/null || true)"
fi
signing_identity="${signing_identity:--}"

# All dependencies are local. Keep build and compiler caches within the checkout.
mkdir -p .build
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
options=(--disable-sandbox --cache-path "$PWD/.build/swiftpm-cache" --manifest-cache local)
swift build "${options[@]}" --product SwitchNET
bin="$(swift build "${options[@]}" --show-bin-path)"
bundle="$PWD/.build/SwitchNET.app"
mkdir -p "$bundle/Contents/MacOS"
install -m 755 "$bin/SwitchNET" "$bundle/Contents/MacOS/SwitchNET"
install -m 644 App/Info.plist "$bundle/Contents/Info.plist"
mkdir -p "$bundle/Contents/Resources"
install -m 644 App/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
codesign --force --sign "$signing_identity" "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
