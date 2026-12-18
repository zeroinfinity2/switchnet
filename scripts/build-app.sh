#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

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
codesign --force --sign "${SWITCHNET_SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
