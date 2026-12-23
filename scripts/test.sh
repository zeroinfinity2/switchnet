#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh

mkdir -p .build
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
options=(--disable-sandbox --cache-path "$PWD/.build/swiftpm-cache" --manifest-cache local)
if [[ "$(uname -s)" == Darwin ]]; then
    developer_dir="${DEVELOPER_DIR:-$(xcode-select -p)}"
    developer_library="$developer_dir/Library/Developer"
    # Standalone Command Line Tools ships Testing but leaves these paths implicit.
    if [[ -d "$developer_library/Frameworks/Testing.framework" ]]; then
        options+=(-Xswiftc -F -Xswiftc "$developer_library/Frameworks")
        options+=(-Xlinker -rpath -Xlinker "$developer_library/Frameworks")
        options+=(-Xlinker -rpath -Xlinker "$developer_library/usr/lib")
    fi
fi
swift test "${options[@]}" --disable-xctest "$@"
