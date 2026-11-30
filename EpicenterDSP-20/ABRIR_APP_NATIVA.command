#!/bin/bash
set -eu
cd "$(dirname "$0")/ios-native"
if [ "${1:-}" = "--global" ]; then
    exec bash ../scripts/global-device.sh --open
else
    xcodegen generate --spec project.yml
    open EpicenterDSP-20.xcodeproj
fi
