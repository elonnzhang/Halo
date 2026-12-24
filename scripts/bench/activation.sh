#!/usr/bin/env bash
# Build and run the activation-path benchmark (scripts/bench/activation.swift)
# against this checkout's Sources/HaloCore, optimized like a release build.
# Arguments pass through: [stamps] [runs] [activations-per-run].
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$ROOT/.build/bench"
mkdir -p "$OUT"
# Top-level code must live in main.swift when compiled with other files.
cp "$ROOT/scripts/bench/activation.swift" "$OUT/main.swift"
swiftc -O -wmo -swift-version 6 -module-name ActivationBench \
    "$ROOT"/Sources/HaloCore/*.swift "$OUT/main.swift" -o "$OUT/activation"
"$OUT/activation" "$@"
