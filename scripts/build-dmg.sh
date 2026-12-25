#!/usr/bin/env bash
# Package dist/Halo.app into a styled macOS .dmg installer window.
#
# Output:
#   dist/Halo-v<version>.dmg
#   dist/Halo-v<version>.dmg.sha256
#
# Prerequisites:
#   - dist/Halo.app already built (run `make app` first, or invoke via `make dmg`)
#   - macOS Finder available in the current GUI session to write .DS_Store
#
# Environment overrides:
#   HALO_DIST_DIR           Output directory (default: dist)
#   HALO_APP_PATH           Source .app bundle (default: ${HALO_DIST_DIR}/Halo.app)
#   HALO_SIGNING_IDENTITY   Optional Developer ID Application identity to sign the .dmg
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="Halo"
DIST_DIR="${HALO_DIST_DIR:-dist}"
APP_PATH="${HALO_APP_PATH:-${DIST_DIR}/${APP_NAME}.app}"
VOL_NAME="Halo"

[[ -d "$APP_PATH" ]] || {
    echo "error: ${APP_PATH} missing — run \`make app\` first" >&2
    exit 1
}

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
BG_DIR="${DIST_DIR}/dmg-assets"
BG_TIFF="${BG_DIR}/background.tiff"
FINAL_DMG="${DIST_DIR}/${APP_NAME}-v${VERSION}.dmg"
FINAL_SHA="${FINAL_DMG}.sha256"

# Layout constants (must stay in sync with scripts/render-dmg-bg.swift)
WIN_W=660
WIN_H=440
# Finder container window bounds include the title bar (~32 pt on modern macOS).
TITLEBAR_H=32
WIN_LEFT=220
WIN_TOP=140
WIN_RIGHT=$((WIN_LEFT + WIN_W))
WIN_BOTTOM=$((WIN_TOP + WIN_H + TITLEBAR_H))

ICON_SIZE=104
TEXT_SIZE=13
# Exact artwork centers in 660×440 background coordinates.
# (Keeping dotfiles at x>=120, y=620 prevents Finder from shifting the icon
# canvas origin when AppleShowAllFiles=1.)
HALO_X=178
APPS_X=482
ICON_Y=224

echo "==> rendering DMG background (v${VERSION})"
swift scripts/render-dmg-bg.swift "$BG_DIR" "v${VERSION}"
[[ -f "$BG_TIFF" ]] || { echo "error: background TIFF missing at ${BG_TIFF}" >&2; exit 1; }

# Prepare temporary workspace and ensure cleanup on exit
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/halo-dmg.XXXXXX")"
STAGING_DIR="${WORK_DIR}/staging"
RW_DMG="${WORK_DIR}/${APP_NAME}-rw.dmg"
MOUNT_DIR="/Volumes/${VOL_NAME}"
ATTACHED_DEV=""

cleanup() {
    if [[ -n "$ATTACHED_DEV" ]]; then
        hdiutil detach "$ATTACHED_DEV" -quiet >/dev/null 2>&1 \
            || hdiutil detach "$ATTACHED_DEV" -force -quiet >/dev/null 2>&1 \
            || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# Detach any stale volume with the same name so Finder writes exact /Volumes/Halo paths
if [[ -d "$MOUNT_DIR" ]]; then
    echo "==> detaching existing ${MOUNT_DIR}"
    hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet
fi

echo "==> staging ${APP_NAME}.app"
mkdir -p "$STAGING_DIR/.background"
ditto "$APP_PATH" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"
cp "$BG_TIFF" "${STAGING_DIR}/.background/background.tiff"

# Compute size with generous headroom so Finder can write .DS_Store cleanly
APP_KB="$(du -sk "$STAGING_DIR" | awk '{print $1}')"
DMG_MB="$(( (APP_KB / 1024) + 32 ))"

echo "==> creating writable disk image (${DMG_MB} MB)"
hdiutil create \
    -srcfolder "$STAGING_DIR" \
    -volname "$VOL_NAME" \
    -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" \
    -format UDRW \
    -size "${DMG_MB}m" \
    "$RW_DMG" >/dev/null

echo "==> attaching writable image"
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
ATTACHED_DEV="$(echo "$ATTACH_OUT" | awk '/\/Volumes\// {print $1; exit}')"
MOUNT_DIR="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\// {print $3; exit}')"
[[ -n "$ATTACHED_DEV" && -d "$MOUNT_DIR" ]] || {
    echo "error: failed to attach ${RW_DMG}" >&2
    echo "$ATTACH_OUT" >&2
    exit 1
}

# Pre-place .VolumeIcon.icns so Finder records an off-canvas Iloc for it too
# (keeping users with AppleShowAllFiles=1 from seeing it overlap the title).
# Finder's `update` may strip it on macOS 26+, so we re-copy and flag it after close.
if [[ -f "Resources/${APP_NAME}.icns" ]]; then
    cp "Resources/${APP_NAME}.icns" "${MOUNT_DIR}/.VolumeIcon.icns"
fi

SETFILE="$(xcrun --find SetFile 2>/dev/null || command -v SetFile || true)"
if [[ -n "$SETFILE" ]]; then
    "$SETFILE" -a V "${MOUNT_DIR}/.background"
    if [[ -f "${MOUNT_DIR}/.VolumeIcon.icns" ]]; then
        "$SETFILE" -a V "${MOUNT_DIR}/.VolumeIcon.icns"
    fi
fi

# Remove Spotlight/FSEvents clutter if created
rm -rf "${MOUNT_DIR}/.fseventsd" "${MOUNT_DIR}/.Trashes" 2>/dev/null || true

echo "==> styling Finder installer window"
osascript <<EOF
tell application "Finder"
    tell disk "${VOL_NAME}"
        open
        delay 1
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        try
            set pathbar visible of container window to false
        end try
        set the bounds of container window to {${WIN_LEFT}, ${WIN_TOP}, ${WIN_RIGHT}, ${WIN_BOTTOM}}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to ${ICON_SIZE}
        set text size of viewOptions to ${TEXT_SIZE}
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "${APP_NAME}.app" of container window to {${HALO_X}, ${ICON_Y}}
        set position of item "Applications" of container window to {${APPS_X}, ${ICON_Y}}
        -- Push dotfiles below the visible canvas so developers with "Show Hidden Files"
        -- enabled never see them overlapping the header artwork.
        try
            set position of item ".background" of container window to {120, 620}
        end try
        try
            set position of item ".fseventsd" of container window to {280, 620}
        end try
        try
            set position of item ".VolumeIcon.icns" of container window to {440, 620}
        end try
        update without registering applications
        delay 2
        close
        delay 2
    end tell
end tell
EOF

# Wait for Finder to flush .DS_Store (including bwsp + icvp) to the mounted image
sync
sleep 1
if [[ ! -f "${MOUNT_DIR}/.DS_Store" ]]; then
    echo "error: .DS_Store was not written on ${MOUNT_DIR}" >&2
    exit 1
fi
python3 - "${MOUNT_DIR}/.DS_Store" <<'PY'
import plistlib, struct, sys

path = sys.argv[1]
data = bytearray(open(path, "rb").read())
missing = [k for k in (b"bwsp", b"icvp", b"Iloc") if k not in data]
if missing:
    sys.stderr.write(f"error: .DS_Store missing required records: {missing}\n")
    sys.exit(1)

# Patch bwsp ShowTabView -> False in-place (exact same byte length) so Finder
# doesn't show a tab bar strip above the custom installer background.
def patch_bplist_bool_inplace(buf: bytearray, target_key: str, new_val: bool) -> bool:
    if buf[:8] != b"bplist00":
        return False
    offset_size, ref_size, num_objects, top_obj, offset_table_offset = struct.unpack(">6xBBQQQ", buf[-32:])
    def read_int(pos, size):
        return int.from_bytes(buf[pos:pos+size], "big")
    offsets = [read_int(offset_table_offset + i * offset_size, offset_size) for i in range(num_objects)]
    def read_obj_size(pos):
        marker = buf[pos]
        info = marker & 0x0F
        if info < 0x0F:
            return info, pos + 1
        int_marker = buf[pos + 1]
        int_size = 1 << (int_marker & 0x0F)
        return read_int(pos + 2, int_size), pos + 2 + int_size
    top_pos = offsets[top_obj]
    if (buf[top_pos] & 0xF0) != 0xD0:
        return False
    count, body = read_obj_size(top_pos)
    keys = [read_int(body + i * ref_size, ref_size) for i in range(count)]
    vals = [read_int(body + (count + i) * ref_size, ref_size) for i in range(count)]
    for idx_k, (k_ref, v_ref) in enumerate(zip(keys, vals)):
        k_pos = offsets[k_ref]
        if (buf[k_pos] & 0xF0) == 0x50:
            k_len, k_body = read_obj_size(k_pos)
            if buf[k_body:k_body+k_len].decode("ascii", errors="ignore") == target_key:
                v_pos = offsets[v_ref]
                want_byte = 0x09 if new_val else 0x08
                if buf[v_pos] == want_byte:
                    return True
                if buf[v_pos] in (0x08, 0x09):
                    if sum(1 for vr in vals if vr == v_ref) == 1:
                        buf[v_pos] = want_byte
                        return True
                    for cand_idx, cand_off in enumerate(offsets):
                        if buf[cand_off] == want_byte:
                            slot = body + (count + idx_k) * ref_size
                            buf[slot:slot+ref_size] = cand_idx.to_bytes(ref_size, "big")
                            return True
    return False

bwsp_idx = data.find(b"bwspblob")
if bwsp_idx != -1:
    length = struct.unpack(">I", data[bwsp_idx+8:bwsp_idx+12])[0]
    bplist = bytearray(data[bwsp_idx+12:bwsp_idx+12+length])
    if patch_bplist_bool_inplace(bplist, "ShowTabView", False):
        # Verify plist remains valid before writing back
        parsed = plistlib.loads(bytes(bplist))
        assert parsed.get("ShowTabView") is False
        data[bwsp_idx+12:bwsp_idx+12+length] = bplist
        open(path, "wb").write(data)
PY
# Install custom volume icon AFTER Finder closes (Finder's `update` call can
# strip a pre-existing .VolumeIcon.icns and custom-icon flag on macOS 26+).
if [[ -f "Resources/${APP_NAME}.icns" ]]; then
    cp "Resources/${APP_NAME}.icns" "${MOUNT_DIR}/.VolumeIcon.icns"
    if [[ -n "$SETFILE" ]]; then
        "$SETFILE" -a C "$MOUNT_DIR"
        "$SETFILE" -a V "${MOUNT_DIR}/.VolumeIcon.icns"
    fi
fi
chmod -Rf go-w "$MOUNT_DIR" 2>/dev/null || true
sync

echo "==> detaching writable image"
for attempt in 1 2 3 4 5; do
    if hdiutil detach "$ATTACHED_DEV" -quiet >/dev/null 2>&1; then
        ATTACHED_DEV=""
        break
    fi
    sleep 1
done
if [[ -n "$ATTACHED_DEV" ]]; then
    hdiutil detach "$ATTACHED_DEV" -force -quiet
    ATTACHED_DEV=""
fi

echo "==> compressing to ${FINAL_DMG}"
rm -f "$FINAL_DMG" "$FINAL_SHA"
hdiutil convert "$RW_DMG" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -o "$FINAL_DMG" >/dev/null

# Sign the DMG if a Developer ID identity is configured
SIGN_ID="${HALO_SIGNING_IDENTITY:-}"
if [[ -n "$SIGN_ID" ]]; then
    echo "==> codesign DMG: ${SIGN_ID}"
    codesign --force --timestamp --sign "$SIGN_ID" "$FINAL_DMG"
fi

(cd "$DIST_DIR" && shasum -a 256 "$(basename "$FINAL_DMG")" | tee "$(basename "$FINAL_SHA")")

du -sh "$FINAL_DMG" | awk '{print "==> done: " $0}'
echo "    open ${FINAL_DMG}   to inspect installer window"
