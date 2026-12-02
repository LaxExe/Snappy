#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

DEV_DIR="$(xcode-select -p)"
if [[ "$DEV_DIR" == *"CommandLineTools"* ]]; then
    FW_DIR="$DEV_DIR/Library/Developer/Frameworks"
    LIB_DIR="$DEV_DIR/Library/Developer/usr/lib"
    exec swift test \
        --disable-xctest \
        --enable-swift-testing \
        -Xswiftc "-F$FW_DIR" \
        -Xlinker "-F$FW_DIR" \
        -Xlinker -rpath -Xlinker "$FW_DIR" \
        -Xlinker -rpath -Xlinker "$LIB_DIR"
else
    exec swift test
fi
