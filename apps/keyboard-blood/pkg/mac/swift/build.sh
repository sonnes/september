#!/bin/sh
# Builds the Swift library that `package.blood` links. Git does not hold the
# library, so run this once before the first `blood` command.
set -eu
cd "$(dirname "$0")"
mkdir -p ../vendor/lib
xcrun swiftc -emit-library -static -parse-as-library -O -swift-version 6 \
    -module-name MacIntelligence -target arm64-apple-macos15.0 \
    Intelligence.swift -o ../vendor/lib/libmacintelligence.a
