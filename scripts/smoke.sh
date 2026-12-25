#!/usr/bin/env bash
# Golden-path UI smoke test for dist/Halo.app.
#
# Runs a throwaway copy under its own bundle id (com.halo.launcher.smoke), with
# its own preferences, log directory, summon chord (⌃⌘J), virtual display
# (CGVirtualDisplay), and in-process virtual pointer so the user's real mouse
# cursor is never moved and Halo's panels stay off physical monitors.
#
# Steps:
#   1. Copy dist/Halo.app, thin it to the host architecture, link the injector
#   2. Spin up a temporary 1440x900 virtual display (falls back gracefully if unavailable)
#   3. Seed the copy's preferences with a known wheel
#   4. Launch with HALO_VIRTUAL_POINTER=1 aimed at the virtual display center
#   5. Run scripts/smoke/golden_path.py, then tear down display and copy
#
# Extra arguments pick steps (hotkey arc grid digit hover). A failing run keeps
# the copy's log in .build/smoke/last.log. HALO_SMOKE_APP tests another bundle
# than dist/Halo.app. Set HALO_SMOKE_VIRTUAL_DISPLAY=0 to skip virtual display.
# Opt-in perf benchmarking env vars:
#   HALO_PERF_LOG=1|true|yes   Pass HALO_PERF_LOG=1 into the launched smoke copy
#   HALO_SMOKE_COPY_LOG=<path> Copy the smoke copy's halo.log before cleanup
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP="${HALO_SMOKE_APP:-dist/Halo.app}"
SMOKE_ID="com.halo.launcher.smoke"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

[[ -d "$APP" ]] || { echo "error: $APP missing — run \`make app\` first" >&2; exit 1; }
if pgrep -f "/halo-smoke\.[^/]*/Halo\.app/Contents/MacOS/Halo" >/dev/null; then
    echo "error: another smoke run is in progress" >&2; exit 1
fi
# A locked screen keeps every panel off screen, so each check would fail.
CONSOLE="$(/usr/sbin/ioreg -n Root -d1 -k IOConsoleUsers)"
if [[ "$CONSOLE" == *'"CGSSessionScreenIsLocked"=Yes'* ]]; then
    echo "error: the screen is locked — unlock it and run again" >&2; exit 1
fi

trap 'echo "error: smoke.sh failed at line $LINENO" >&2' ERR

ARCH="$(uname -m)"
# Resolved so it matches the process path pgrep sees (/private/var/…).
WORK="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/halo-smoke.XXXXXX")" && pwd -P)"
COPY="$WORK/Halo.app"
BIN="$COPY/Contents/MacOS/Halo"
LOG="$WORK/logs/halo.log"
VDISPLAY_PID=""
VDISPLAY_FIFO=""

front_bundle() { lsappinfo info -only bundleid "$(lsappinfo front)" | sed -n 's/.*"\(.*\)".*/\1/p'; }
FRONT_BEFORE="$(front_bundle)"
CALC_WAS_RUNNING=0
pgrep -x Calculator >/dev/null && CALC_WAS_RUNNING=1

cleanup() {
    pkill -f "$BIN" 2>/dev/null || true
    for _ in {1..30}; do pgrep -f "$BIN" >/dev/null || break; sleep 0.1; done
    pkill -9 -f "$BIN" 2>/dev/null || true
    if [[ -n "${HALO_SMOKE_COPY_LOG:-}" && -f "$LOG" ]]; then
        mkdir -p "$(dirname "$HALO_SMOKE_COPY_LOG")"
        cp "$LOG" "$HALO_SMOKE_COPY_LOG" 2>/dev/null || true
    fi
    if [[ -n "$VDISPLAY_PID" ]]; then
        kill "$VDISPLAY_PID" 2>/dev/null || true
        wait "$VDISPLAY_PID" 2>/dev/null || true
    fi
    exec 3>&- 2>/dev/null || true
    defaults delete "$SMOKE_ID" >/dev/null 2>&1 || true
    rm -f "$HOME/Library/Preferences/$SMOKE_ID.plist"
    [[ -d "$COPY" ]] && "$LSREGISTER" -u "$COPY" >/dev/null 2>&1 || true
    (( CALC_WAS_RUNNING )) || pkill -x Calculator 2>/dev/null || true
    if [[ -n "$FRONT_BEFORE" && -x "$WORK/probe" ]]; then "$WORK/probe" activate "$FRONT_BEFORE" || true; fi
    rm -rf "$WORK"
}
trap cleanup EXIT

echo "==> build smoke tools ($ARCH)"
mkdir -p "$WORK/ipc" "$WORK/logs"
clang -dynamiclib -fobjc-arc -arch "$ARCH" -mmacosx-version-min=13.0 \
    -framework AppKit -framework Carbon \
    scripts/smoke/SmokeInjector.m -o "$WORK/libHaloSmoke.dylib"
clang -fobjc-arc -arch "$ARCH" -mmacosx-version-min=13.0 \
    -framework AppKit -framework CoreGraphics \
    scripts/smoke/VirtualDisplay.m -o "$WORK/vdisplay"
swiftc -O scripts/smoke/probe.swift -o "$WORK/probe"

# Spin up an isolated 1440x900 virtual display so Halo renders off the user's
# physical screen. Keep stdin open on fd 3 so vdisplay exits automatically if
# this script terminates unexpectedly.
VP_ARGS=(--env HALO_VIRTUAL_POINTER=1)
if [[ "${HALO_SMOKE_VIRTUAL_DISPLAY:-1}" != "0" ]]; then
    VDISPLAY_FIFO="$WORK/vdisplay.in"
    mkfifo "$VDISPLAY_FIFO"
    "$WORK/vdisplay" <"$VDISPLAY_FIFO" >"$WORK/vdisplay.out" 2>"$WORK/vdisplay.err" &
    VDISPLAY_PID=$!
    exec 3>"$VDISPLAY_FIFO"
    VD_LINE=""
    for _ in {1..40}; do
        if grep -q "^ready " "$WORK/vdisplay.out" 2>/dev/null; then
            VD_LINE="$(grep -m1 "^ready " "$WORK/vdisplay.out")"
            break
        fi
        kill -0 "$VDISPLAY_PID" 2>/dev/null || break
        sleep 0.1
    done
    if [[ -n "$VD_LINE" ]]; then
        read -r _ VD_ID VD_MIDX VD_MIDY VD_X VD_Y VD_W VD_H <<< "$VD_LINE"
        echo "==> virtual display ready (id=$VD_ID, ${VD_W%.*}x${VD_H%.*} at ${VD_X%.*},${VD_Y%.*})"
        VP_ARGS+=(--env HALO_VIRTUAL_POINTER_X="$VD_MIDX" --env HALO_VIRTUAL_POINTER_Y="$VD_MIDY")
    else
        echo "==> virtual display unavailable ($(tr '\n' ' ' <"$WORK/vdisplay.err" 2>/dev/null)); continuing with virtual pointer only"
        kill "$VDISPLAY_PID" 2>/dev/null || true
        VDISPLAY_PID=""
    fi
fi

echo "==> prepare $SMOKE_ID copy"
ditto "$APP" "$COPY"
if lipo "$BIN" -info | grep -q "^Architectures in the fat file"; then
    lipo "$BIN" -thin "$ARCH" -output "$WORK/Halo.thin"
else
    cp "$BIN" "$WORK/Halo.thin"
fi
codesign --remove-signature "$WORK/Halo.thin"
python3 scripts/smoke/add_load_command.py "$WORK/Halo.thin" "@executable_path/../Frameworks/libHaloSmoke.dylib"
mv "$WORK/Halo.thin" "$BIN"
mkdir -p "$COPY/Contents/Frameworks"
mv "$WORK/libHaloSmoke.dylib" "$COPY/Contents/Frameworks/"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $SMOKE_ID" "$COPY/Contents/Info.plist"
codesign --force -s - "$COPY/Contents/Frameworks/libHaloSmoke.dylib"
codesign --force -s - "$COPY"
codesign --verify "$COPY"

defaults delete "$SMOKE_ID" >/dev/null 2>&1 || true
# Pins are JSON-encoded [String?] Data, one entry per slot; slot 3 sits at 4:30.
PINS='["com.apple.finder","com.apple.Notes","com.apple.TextEdit","com.apple.calculator","com.apple.Preview","com.apple.iCal","com.apple.Safari","com.apple.systempreferences"]'
defaults write "$SMOKE_ID" halo.prefs.pinnedSlots.v1 -data "$(printf '%s' "$PINS" | xxd -p | tr -d '\n')"
defaults write "$SMOKE_ID" halo.prefs.slotCount -int 8
defaults write "$SMOKE_ID" halo.prefs.hotkey.keyCode -int 38   # J
defaults write "$SMOKE_ID" halo.prefs.hotkey.mods -int 5       # ⌃⌘
defaults write "$SMOKE_ID" halo.prefs.doubleTapTrigger -string middleMouse
defaults write "$SMOKE_ID" halo.prefs.numberKeyCommit -bool true
defaults write "$SMOKE_ID" halo.prefs.showAllProfile -bool true
defaults write "$SMOKE_ID" halo.prefs.soundEffectsEnabled -bool false
defaults write "$SMOKE_ID" halo.onboarding.shown -bool true
defaults write "$SMOKE_ID" halo.welcome.shown -bool true

echo "==> launch with virtual pointer (your physical mouse stays free)"
: > "$WORK/ipc/out"
LAUNCH_ENV_ARGS=(--env HALO_SMOKE_DIR="$WORK/ipc" --env HALO_LOG_DIR="$WORK/logs")
case "$(printf '%s' "${HALO_PERF_LOG:-0}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes) LAUNCH_ENV_ARGS+=(--env HALO_PERF_LOG=1) ;;
esac
open -n "${LAUNCH_ENV_ARGS[@]}" "${VP_ARGS[@]}" "$COPY"
for _ in {1..100}; do grep -q "^ready" "$WORK/ipc/out" && break; sleep 0.1; done
grep -q "^ready" "$WORK/ipc/out" || { echo "error: smoke copy did not load the injector" >&2; exit 1; }
PID="$(pgrep -f "$BIN" | head -1 || true)"
[[ -n "$PID" ]] || { echo "error: smoke copy is not running" >&2; exit 1; }
for _ in {1..50}; do grep -q "Registered hotkey" "$LOG" 2>/dev/null && break; sleep 0.1; done
grep -q "Registered hotkey ⌃⌘" "$LOG" 2>/dev/null \
    || { echo "error: the smoke copy could not register ⌃⌘J (taken by another app?)" >&2; exit 1; }
grep -q "pins: 8" "$LOG" \
    || { echo "error: the seeded wheel was not loaded: $(grep -m1 'Migrated legacy' "$LOG")" >&2; exit 1; }
sleep 1

status=0
HALO_SMOKE_DIR="$WORK/ipc" HALO_SMOKE_PID="$PID" HALO_SMOKE_LOG="$LOG" HALO_SMOKE_PROBE="$WORK/probe" \
    python3 scripts/smoke/golden_path.py "$@" || status=$?
if (( status != 0 )); then
    mkdir -p .build/smoke
    cp "$LOG" .build/smoke/last.log 2>/dev/null || true
    echo "smoke copy log: .build/smoke/last.log" >&2
fi
exit "$status"
