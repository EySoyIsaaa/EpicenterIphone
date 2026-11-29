#!/bin/bash
set -eu
cd "$(dirname "$0")/ios-native"
if [ "${1:-}" = "--global" ]; then
    xcodegen generate --spec project-global.yml
    open EpicenterDSP-Fusion-Global.xcodeproj
else
    xcodegen generate
    open EpicenterDSP-Fusion-DEV.xcodeproj
fi
