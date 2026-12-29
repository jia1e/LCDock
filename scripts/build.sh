#!/usr/bin/env bash
# Build the arm64 iOS dylib with a normal Xcode installation.
# (The checked-in LCDock.xcodeproj is generated from project.yml.)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate
fi

DERIVED="${DERIVED_DATA:-$ROOT/build}"
xcodebuild \
    -project LCDock.xcodeproj \
    -scheme LCDock \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    build

DYLIB="$(find "$DERIVED/Build/Products" -maxdepth 2 -name LCDock.dylib | head -n 1)"
if [[ -z "$DYLIB" ]]; then
    echo "LCDock.dylib not found under $DERIVED/Build/Products" >&2
    exit 1
fi
mkdir -p "$ROOT/dist"
cp "$DYLIB" "$ROOT/dist/LCDock.dylib"
(cd "$ROOT/dist" && shasum -a 256 LCDock.dylib > SHA256SUMS)
echo "Wrote $ROOT/dist/LCDock.dylib"
echo "Wrote $ROOT/dist/SHA256SUMS"
