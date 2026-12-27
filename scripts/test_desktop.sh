#!/bin/bash
# Run the native desktop tests without launching MacTools.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
toolchain="$(xcrun --find swiftc)"
developer="$(cd "$(dirname "$toolchain")/../.." && pwd)"
frameworks="$developer/Library/Developer/Frameworks"
plugins="$developer/usr/lib/swift/host/plugins/testing"

# Standalone Command Line Tools install Swift Testing outside the default
# framework and macro search paths. Full Xcode configures both itself.
if [[ -d "$frameworks/Testing.framework" && -f "$plugins/libTestingMacros.dylib" ]]; then
    set -- -Xswiftc -plugin-path -Xswiftc "$plugins" \
        -Xswiftc -F -Xswiftc "$frameworks" \
        -Xlinker -F -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$frameworks" "$@"
fi

exec xcrun swift test --package-path "$root/desktop" --disable-xctest "$@"
