# Sourced by the other scripts. SwiftUI in the macOS 27 SDK needs macros that only full Xcode includes,
# so use Xcode when it is installed, even if the Command Line Tools are selected.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
