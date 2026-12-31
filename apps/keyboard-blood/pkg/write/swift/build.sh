#!/bin/sh
# Builds SeptemberKit from the sources of the Swift app, and the bridge of
# `Bridge.swift` over it, as static libraries. Git does not hold them, so run
# this once before the first `blood` command. SeptemberKit takes about a
# minute, so it builds again only when one of its sources changed.
set -eu
cd "$(dirname "$0")"
KIT=../../../../keyboard/Sources/SeptemberKit
LIB=../vendor/lib
mkdir -p "$LIB"
swift() {
    xcrun swiftc -emit-library -static -parse-as-library -wmo -O -swift-version 6 -target arm64-apple-macos15.0 "$@"
}
if [ ! -e "$LIB/libseptemberkit.a" ] || [ -n "$(find "$KIT" Resources.swift build.sh -newer "$LIB/libseptemberkit.a" -type f)" ]; then
    find "$KIT" -name '*.swift' | sort > "$LIB/sources.txt"
    swift -module-name SeptemberKit -emit-module -emit-module-path "$LIB/SeptemberKit.swiftmodule" \
        @"$LIB/sources.txt" Resources.swift -o "$LIB/libseptemberkit.a"
fi
swift -module-name WriteBridge -I "$LIB" Bridge.swift Probe.swift Snapshot.swift -o "$LIB/libwritebridge.a"
