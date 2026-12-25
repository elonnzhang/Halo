#!/usr/bin/env bash
# Package Halo as a proper macOS .app bundle.
#
# Steps:
#   1. swift build -c release for arm64 + x86_64 in one universal pass
#   2. Assemble dist/Halo.app/Contents/{MacOS,Resources}
#   3. Copy executable + Info.plist + Halo.icns
#   4. Ad-hoc codesign (so Gatekeeper at least lets the user open it once)
#
# Output: dist/Halo.app (universal: arm64 + x86_64, macOS 13+)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="Halo"
BUNDLE_NAME="${APP_NAME}.app"
# HALO_DIST_DIR builds elsewhere, e.g. to measure a change while dist/Halo.app runs.
DIST_DIR="${HALO_DIST_DIR:-dist}"
APP_PATH="${DIST_DIR}/${BUNDLE_NAME}"
CONTENTS="${APP_PATH}/Contents"
MACOS="${CONTENTS}/MacOS"
RESOURCES="${CONTENTS}/Resources"

CONFIG="${BUILD_CONFIG:-release}"

# Swift Build, SwiftPM's default engine, hands the linker only --sysroot, so the
# linker records the deployment target as the SDK version in LC_BUILD_VERSION.
# macOS 26+ then treats Halo as a pre-26 app and withholds the system Liquid
# Glass design: the glass sidebar, scroll edge effects and the new control
# styles. Name the platform so the binary records the SDK actually in use.
# The minimum is the deployment target and must match `platforms` in Package.swift.
DEPLOYMENT_TARGET="13.0"
SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || true)"
EXPECTED_SDK="${SDK_VERSION:-$DEPLOYMENT_TARGET}"
ARCH_FLAGS=(-c "$CONFIG" --arch arm64 --arch x86_64
    -Xlinker -platform_version -Xlinker macos
    -Xlinker "$DEPLOYMENT_TARGET" -Xlinker "$EXPECTED_SDK")
echo "==> swift build (${CONFIG}) universal: arm64 + x86_64, SDK ${EXPECTED_SDK}"
swift build "${ARCH_FLAGS[@]}"
# The output layout depends on the build engine, so ask SwiftPM where it put things.
BIN_DIR="$(swift build "${ARCH_FLAGS[@]}" --show-bin-path)"
UNIVERSAL_BIN="${BIN_DIR}/${APP_NAME}"
[[ -x "$UNIVERSAL_BIN" ]] || { echo "error: build missing at $UNIVERSAL_BIN" >&2; exit 1; }
for arch in arm64 x86_64; do
    lipo "$UNIVERSAL_BIN" -verify_arch "$arch" \
        || { echo "error: $UNIVERSAL_BIN lacks $arch slice" >&2; exit 1; }
    RECORDED_SDK="$(otool -arch "$arch" -l "$UNIVERSAL_BIN" \
        | awk '/LC_BUILD_VERSION/ {seen = 1} seen && $1 == "sdk" {print $2; seen = 0}')"
    [[ "$RECORDED_SDK" == "$EXPECTED_SDK" ]] || {
        echo "error: $arch slice records SDK ${RECORDED_SDK:-none}, expected $EXPECTED_SDK;" \
             "macOS 26+ would keep Halo in the pre-Liquid-Glass look" >&2
        exit 1
    }
done

echo "==> assemble ${APP_PATH}"
rm -rf "$APP_PATH"
mkdir -p "$MACOS" "$RESOURCES"

cp "$UNIVERSAL_BIN" "$MACOS/$APP_NAME"
lipo -info "$MACOS/$APP_NAME" | sed 's/^/    /'

cp Resources/Info.plist "$CONTENTS/Info.plist"

# Make sure the icon exists. If not, regenerate it.
if [[ ! -f Resources/Halo.icns ]]; then
    echo "==> rebuilding icon"
    swift scripts/render-icon.swift Resources/Halo.iconset
    iconutil -c icns Resources/Halo.iconset -o Resources/Halo.icns
fi
cp Resources/Halo.icns "$RESOURCES/Halo.icns"

# Copy *.lproj localization bundles. SwiftUI `Text("key")` looks up keys
# from `Bundle.main`, so dropping `<lang>.lproj/Localizable.strings` into
# the .app's main Resources is enough for system locale to pick them up.
for lproj in Resources/*.lproj; do
    [ -d "$lproj" ] || continue
    cp -R "$lproj" "$RESOURCES/"
done

# PermissionFlow's helper-panel strings ship as a SwiftPM resource bundle that
# it looks up in Contents/Resources at runtime; without it the panel falls
# back to English. MIT requires its notice to travel with the binary, so
# bundle the license too.
PF_BUNDLE="${BIN_DIR}/PermissionFlow_PermissionFlow.bundle"
PF_LICENSE=".build/checkouts/PermissionFlow/LICENSE"
[[ -d "$PF_BUNDLE" ]] || { echo "error: PermissionFlow resource bundle missing at $PF_BUNDLE" >&2; exit 1; }
[[ -f "$PF_LICENSE" ]] || { echo "error: PermissionFlow LICENSE missing at $PF_LICENSE" >&2; exit 1; }
cp -R "$PF_BUNDLE" "$RESOURCES/"
cp "$PF_LICENSE" "$RESOURCES/PermissionFlow-LICENSE.txt"

# Stamp PkgInfo (some Finder paths still read it)
printf 'APPL????' > "$CONTENTS/PkgInfo"

# Codesign: Developer ID Application if the env var points at one,
# otherwise ad-hoc. Set HALO_SIGNING_IDENTITY="Developer ID Application:
# Your Name (TEAMID)" to enable. Hardened runtime is on for Developer ID
# so notarization is possible; ad-hoc skips it because notarization isn't
# going to happen.
SIGN_ID="${HALO_SIGNING_IDENTITY:-}"
if [[ -n "$SIGN_ID" ]]; then
    echo "==> codesign (Developer ID, hardened runtime): $SIGN_ID"
    codesign \
        --force --deep \
        --options runtime \
        --timestamp \
        --sign "$SIGN_ID" \
        "$APP_PATH"
else
    echo "==> ad-hoc codesign (set HALO_SIGNING_IDENTITY for Developer ID + notarization)"
    codesign --force --deep --sign - "$APP_PATH"
fi

echo "==> verify"
codesign --verify --verbose=2 "$APP_PATH" 2>&1 | sed 's/^/    /'
plutil -lint "$CONTENTS/Info.plist" | sed 's/^/    /'

# Gatekeeper sanity (informational — fails on ad-hoc, that's fine).
echo "==> spctl assess (informational)"
spctl --assess --verbose=2 --type execute "$APP_PATH" 2>&1 | sed 's/^/    /' || true

du -sh "$APP_PATH" | awk '{print "==> done: " $0}'
echo "    install: cp -R ${APP_PATH} /Applications/"
echo "    run:     open ${APP_PATH}"
