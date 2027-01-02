#!/usr/bin/env bash
# Build the arm64 iOS framework with a normal Xcode installation.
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

FRAMEWORK="$(find "$DERIVED/Build/Products" -maxdepth 2 -type d -name LCDock.framework | head -n 1)"
if [[ -z "$FRAMEWORK" ]]; then
    echo "LCDock.framework not found under $DERIVED/Build/Products" >&2
    exit 1
fi

DIST="$ROOT/dist"
mkdir -p "$DIST"
rm -rf "$DIST/LCDock.framework"
rm -f "$DIST/LCDock.framework.zip" "$DIST/SHA256SUMS" "$DIST/LCDock.dylib"
cp -R "$FRAMEWORK" "$DIST/LCDock.framework"
for language in en zh-Hans; do
    if [[ ! -f "$DIST/LCDock.framework/$language.lproj/Localizable.strings" ]]; then
        echo "Missing $language localization in LCDock.framework" >&2
        exit 1
    fi
done
xattr -cr "$DIST/LCDock.framework"
# arm64 iOS uses 16KiB code-signing pages.  Do not rely on the host's
# codesign default: older macOS versions default to 4KiB,
# which passes codesign --verify locally but is rejected on-device.
codesign --force --sign - --pagesize 16384 "$DIST/LCDock.framework"

SIGN_INFO="$(codesign -dv --verbose=4 "$DIST/LCDock.framework" 2>&1)"
if ! grep -q '^Page size=16384$' <<< "$SIGN_INFO"; then
    echo "LCDock.framework was not signed with a 16KiB code-signing page size." >&2
    exit 1
fi

# A release asset must be a single file; zip the framework bundle.
ditto -c -k --keepParent "$DIST/LCDock.framework" "$DIST/LCDock.framework.zip"
(cd "$DIST" && shasum -a 256 LCDock.framework.zip > SHA256SUMS)
echo "Wrote $DIST/LCDock.framework"
echo "Wrote $DIST/LCDock.framework.zip"
echo "Wrote $DIST/SHA256SUMS"
