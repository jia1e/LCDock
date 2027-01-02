#!/usr/bin/env bash
# Package the Release framework produced by `xtool dev build`.
#
# xtool leaves the full product (with Headers and Modules) in DerivedData;
# LCDockBuildHost.app/Frameworks contains only the stripped app-embed copy.
# Always package the full product, fill in the Swift source-info that xtool
# does not copy into the bundle, and force the arm64 iOS 16KiB code-signing
# page size.  Older macOS codesign defaults to 4KiB, which produces a bundle
# that passes codesign --verify on the build host but is rejected on-device.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DERIVED="${XTOOL_DERIVED_DATA:-$ROOT/xtool/.xtool-tmp/DerivedData}"
FRAMEWORK="${1:-$DERIVED/Products/Release-iphoneos/LCDock.framework}"

if [[ ! -d "$FRAMEWORK" || ! -f "$FRAMEWORK/Info.plist" || ! -f "$FRAMEWORK/LCDock" ]]; then
    echo "No xtool Release framework found at $FRAMEWORK" >&2
    echo "Run: xtool dev build --configuration release --scheme LCDockBuildHost" >&2
    exit 1
fi

FRAMEWORK="$(cd "$FRAMEWORK" && pwd -P)"
for required in Headers Modules; do
    if [[ ! -d "$FRAMEWORK/$required" ]]; then
        echo "$FRAMEWORK is not the full xtool framework product ($required is missing)." >&2
        echo "Use the framework from DerivedData/Products/Release-iphoneos, not LCDockBuildHost.app/Frameworks." >&2
        exit 1
    fi
done

DIST="$ROOT/dist"
mkdir -p "$DIST"
rm -rf "$DIST/LCDock.framework"
rm -f "$DIST/LCDock.framework.zip" "$DIST/SHA256SUMS"
cp -R "$FRAMEWORK" "$DIST/LCDock.framework"

# xcodebuild includes this Project source-info in the framework; xtool's
# archive leaves it in the build intermediates.  Copy it when needed so the
# local package has the same layout as the Xcode/CI framework.
SOURCEINFO="$DIST/LCDock.framework/Modules/LCDock.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo"
if [[ ! -f "$SOURCEINFO" ]]; then
    if [[ ! -f "$DERIVED/Intermediates.noindex/LCDock.build/Release-iphoneos/LCDock.build/Objects-normal/arm64/LCDock.swiftsourceinfo" ]]; then
        echo "Missing Swift source-info for the xtool framework." >&2
        exit 1
    fi
    mkdir -p "$(dirname "$SOURCEINFO")"
    cp "$DERIVED/Intermediates.noindex/LCDock.build/Release-iphoneos/LCDock.build/Objects-normal/arm64/LCDock.swiftsourceinfo" "$SOURCEINFO"
fi

for language in en zh-Hans; do
    if [[ ! -f "$DIST/LCDock.framework/$language.lproj/Localizable.strings" ]]; then
        echo "Missing $language localization in LCDock.framework" >&2
        exit 1
    fi
done

xattr -cr "$DIST/LCDock.framework"
codesign --force --sign - --pagesize 16384 "$DIST/LCDock.framework"

SIGN_INFO="$(codesign -dv --verbose=4 "$DIST/LCDock.framework" 2>&1)"
if ! grep -q '^Page size=16384$' <<< "$SIGN_INFO"; then
    echo "LCDock.framework was not signed with a 16KiB code-signing page size." >&2
    exit 1
fi
codesign --verify --strict "$DIST/LCDock.framework"

ditto -c -k --keepParent "$DIST/LCDock.framework" "$DIST/LCDock.framework.zip"
(cd "$DIST" && shasum -a 256 LCDock.framework.zip > SHA256SUMS)

echo "Wrote $DIST/LCDock.framework"
echo "Wrote $DIST/LCDock.framework.zip"
echo "Wrote $DIST/SHA256SUMS"
