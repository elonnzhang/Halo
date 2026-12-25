#!/usr/bin/env bash
# Automated HALO_PERF_LOG=1 benchmark harness backed by scripts/smoke.sh.
#
# Usage:
#   scripts/bench-perf.sh [options] [--] [smoke steps...]
#   scripts/bench-perf.sh --parse [logfile] [--json] [--sort <field>]
#
# Options:
#   --parse [FILE]   Analyze an existing halo.log without launching Halo
#                    (defaults to ~/Library/Logs/Halo/halo.log when omitted)
#   --json           Emit JSON instead of a Markdown table
#   --sort <field>   Sort metrics by name|count|min|median|p95|max
#   -h, --help       Show this help text
#
# Remaining arguments are forwarded to scripts/smoke.sh (e.g. hotkey arc grid).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

usage() {
    cat <<'EOF'
Usage:
  scripts/bench-perf.sh [--json] [--sort <field>] [--] [smoke steps...]
  scripts/bench-perf.sh --parse [logfile] [--json] [--sort <field>]

Options:
  --parse [FILE]   Parse an existing halo.log without launching Halo
                   (default: ~/Library/Logs/Halo/halo.log)
  --json           Output JSON instead of a Markdown table
  --sort <field>   Sort metrics by: name, count, min, median, p95, max
  -h, --help       Show this help
EOF
}

PARSE_MODE=0
PARSE_FILE=""
JSON_MODE=0
PARSE_ARGS=()
SMOKE_ARGS=()

while (( $# > 0 )); do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --parse)
            PARSE_MODE=1
            shift
            if (( $# > 0 )) && [[ "$1" != --* ]]; then
                PARSE_FILE="$1"
                shift
            fi
            ;;
        --parse=*)
            PARSE_MODE=1
            PARSE_FILE="${1#*=}"
            shift
            ;;
        --json)
            JSON_MODE=1
            PARSE_ARGS+=(--json)
            shift
            ;;
        --sort)
            if (( $# < 2 )); then
                echo "error: --sort requires a field name" >&2
                exit 2
            fi
            PARSE_ARGS+=(--sort "$2")
            shift 2
            ;;
        --sort=*)
            PARSE_ARGS+=(--sort "${1#*=}")
            shift
            ;;
        --)
            shift
            while (( $# > 0 )); do
                SMOKE_ARGS+=("$1")
                shift
            done
            ;;
        *)
            SMOKE_ARGS+=("$1")
            shift
            ;;
    esac
done

if (( PARSE_MODE )); then
    TARGET_LOG="${PARSE_FILE:-$HOME/Library/Logs/Halo/halo.log}"
    if [[ ! -f "$TARGET_LOG" ]]; then
        echo "error: log file not found: $TARGET_LOG" >&2
        exit 1
    fi
    exec python3 scripts/bench/parse_perf_log.py ${PARSE_ARGS[@]+"${PARSE_ARGS[@]}"} "$TARGET_LOG"
fi

APP="${HALO_SMOKE_APP:-dist/Halo.app}"
if [[ ! -d "$APP" ]]; then
    echo "error: $APP missing — run \`make app\` first" >&2
    exit 1
fi

CONSOLE="$(/usr/sbin/ioreg -n Root -d1 -k IOConsoleUsers)"
if [[ "$CONSOLE" == *'"CGSSessionScreenIsLocked"=Yes'* ]]; then
    echo "error: the screen is locked — unlock it and run again" >&2
    exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/halo-bench-perf.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

TMP_LOG="$WORK/halo.perf.log"
SMOKE_OUT="$WORK/smoke.out"

smoke_status=0
if (( JSON_MODE )); then
    HALO_PERF_LOG=1 HALO_SMOKE_COPY_LOG="$TMP_LOG" \
        bash scripts/smoke.sh ${SMOKE_ARGS[@]+"${SMOKE_ARGS[@]}"} 2>&1 | tee "$SMOKE_OUT" >&2 || smoke_status=$?
else
    HALO_PERF_LOG=1 HALO_SMOKE_COPY_LOG="$TMP_LOG" \
        bash scripts/smoke.sh ${SMOKE_ARGS[@]+"${SMOKE_ARGS[@]}"} 2>&1 | tee "$SMOKE_OUT" || smoke_status=$?
fi

if [[ ! -f "$TMP_LOG" ]]; then
    echo "error: smoke run did not produce a perf log at $TMP_LOG" >&2
    exit $(( smoke_status != 0 ? smoke_status : 1 ))
fi

if (( ! JSON_MODE )); then
    echo ""
    echo "==> Halo perf summary (HALO_PERF_LOG=1)"
fi
python3 scripts/bench/parse_perf_log.py \
    ${PARSE_ARGS[@]+"${PARSE_ARGS[@]}"} \
    --smoke-output "$SMOKE_OUT" \
    "$TMP_LOG"

exit "$smoke_status"
