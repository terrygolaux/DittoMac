#!/bin/sh
# Renders the presentation video and its poster: docs/demo.mp4 and docs/demo.png. Needs ffmpeg.
# The panel shown is the app's own view, compiled from DittoMac/ and filled with sample entries.
set -eu

cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

# Everything but the app's entry point; DEBUG enables -UITestMode, which keeps the real history away.
find DittoMac -name '*.swift' ! -name DittoMacApp.swift -print0 | xargs -0 swiftc -parse-as-library \
    -swift-version 5 -default-isolation MainActor -enable-upcoming-feature MemberImportVisibility \
    -D DEBUG -suppress-warnings -o "$build/make-video" Scripts/make-video.swift DittoMacCLI/CLI.swift

"$build/make-video" -UITestMode -AppleLanguages '(fr)' -AppleLocale fr_FR \
    -AppleICUForce12HourTime NO -AppleICUForce24HourTime YES
