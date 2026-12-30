#!/bin/sh
# Sync LCDock's version string from the Xcode build setting.
# project.yml's MARKETING_VERSION is the single source of truth.
set -euo pipefail

: "${SRCROOT:?run this from an Xcode build phase}"
VERSION="${MARKETING_VERSION:?MARKETING_VERSION is not set}"

FILE="$SRCROOT/LCDock/DockInfo.swift"
TMP="${FILE}.tmp.$$"

awk -v version="$VERSION" '
    /^    static let version = / && !done {
        print "    static let version = \"" version "\""
        done = 1
        next
    }
    { print }
' "$FILE" > "$TMP"

if ! grep -q "static let version = \"$VERSION\"" "$TMP"; then
    rm -f "$TMP"
    echo "generate-dock-info.sh: could not update DockInfo.swift" >&2
    exit 1
fi

if cmp -s "$TMP" "$FILE"; then
    rm -f "$TMP"
else
    mv "$TMP" "$FILE"
fi
