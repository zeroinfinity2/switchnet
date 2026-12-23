#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh

[[ "$(uname -s)" == Darwin ]] || { echo "This test requires macOS." >&2; exit 1; }
signing_identity="${SWITCHNET_SIGN_IDENTITY:-$(git config --local --get switchnet.signingIdentity || true)}"
[[ -n "$signing_identity" && "$signing_identity" != - ]] || {
    echo "Configure an Apple Development signing identity before testing rebuild access." >&2
    exit 1
}
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
options=(--disable-sandbox --cache-path "$PWD/.build/swiftpm-cache" --manifest-cache local)
swift build "${options[@]}" --target SwitchNETCore
bin="$(swift build "${options[@]}" --show-bin-path)"
test_root=$(mktemp -d /private/tmp/switchnet-keychain-test.XXXXXX)
bundle="$test_root/SwitchNET.app"
test_bin="$bundle/Contents/MacOS/SwitchNET"
test_service="local.switchnet.testing.saved-wifi.$(uuidgen)"

cleanup() {
    if [[ -x "$test_bin" ]]; then
        if ! "$test_bin" cleanup "$test_service"; then
            echo "Synthetic fixture cleanup failed. Remove the test service entries in Keychain Access." >&2
        fi
    fi
}
trap cleanup EXIT
mkdir -p "$bundle/Contents/MacOS"
install -m 644 App/Info.plist "$bundle/Contents/Info.plist"
compile() {
    swiftc -parse-as-library -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        -I "$bin" "$@" scripts/keychain-storage-smoke.swift \
        Sources/SwitchNET/MacOSCredentialKeychain.swift "$bin/SwitchNETCore.o" -o "$test_bin"
    codesign --force --sign "$signing_identity" "$bundle"
    codesign --verify --strict "$bundle"
}
compile
"$test_bin" create "$test_service"
# Every ad hoc signed release looks like a different app to the Keychain.
updated="$test_root/Updated.app"
ditto "$bundle" "$updated"
codesign --force --sign - "$updated"
"$updated/Contents/MacOS/SwitchNET" blocked "$test_service"
compile -D STORAGE_REBUILT
"$test_bin" verify "$test_service"
