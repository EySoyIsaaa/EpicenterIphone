#!/bin/bash
set -eu
cd "$(dirname "$0")/ios-native"
if [ "${1:-}" = "--global" ]; then
    xcodegen generate --spec project-global.yml
    open EpicenterDSP-20-Global.xcodeproj
else
    xcodegen generate --spec project.yml
    open EpicenterDSP-20.xcodeproj
fi
