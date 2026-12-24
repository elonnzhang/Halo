#!/usr/bin/env bash
# Generate a reproducible visual regression contact-sheet PNG for Halo.
#
# Renders Halo's critical wheel states (Idle, Hovered + Label Chip, High
# Contrast, Action Arc with hovered & AX-gated chips, and Multi-Profile Tab
# Bar) across Dark and Light appearances over synthetic backdrops — with zero
# Screen Recording or Accessibility permissions required.
#
# Usage:
#   scripts/visual-check.sh [output-png-path]
#
# Default output path: /tmp/halo-visual-sheet.png
set -euo pipefail

OUT="${1:-/tmp/halo-visual-sheet.png}"
if [[ "$OUT" != /* ]]; then
    OUT="$PWD/$OUT"
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

mkdir -p "$(dirname "$OUT")"

echo "==> Rendering Halo visual contact sheet -> $OUT"
HALO_VISUAL_SHEET_OUT="$OUT" swift test --filter VisualContactSheetTests

if [[ ! -f "$OUT" ]]; then
    echo "error: expected contact sheet was not created at $OUT" >&2
    exit 1
fi

echo "==> Contact sheet written: $OUT"
sips -g pixelWidth -g pixelHeight "$OUT"
