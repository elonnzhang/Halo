#!/usr/bin/env python3
"""Parse Halo [perf] log lines and optional smoke latency summaries.

Stdlib-only parser for `HALO_PERF_LOG=1` output from `PerfSignpost`
(`<timestamp> [INFO ] [perf] <name> <ms> ms`) and optional summary lines
emitted by `scripts/smoke/golden_path.py`.

Examples:
    python3 scripts/bench/parse_perf_log.py ~/Library/Logs/Halo/halo.log
    python3 scripts/bench/parse_perf_log.py --json --smoke-output smoke.out halo.log
    python3 scripts/bench/parse_perf_log.py --self-test
"""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
import math
import re
import statistics
import sys
from typing import Iterable, Sequence

# Matches PerfSignpost's `[perf] <name> <ms> ms` format (with or without
# timestamp/level prefix, and tolerating optional `took` / space before `ms`).
PERF_LINE_RE = re.compile(
    r"\[perf\]\s+(?P<name>.+?)\s+(?P<ms>\d+(?:\.\d+)?)\s*ms\s*$"
)

# Matches golden_path.py summary lines, e.g.:
#   summon → wheel on screen: median 42 ms, max 68 ms (6 samples)
SMOKE_SUMMARY_RE = re.compile(
    r"^\s*(?P<label>.+?):\s*median\s+(?P<median>\d+(?:\.\d+)?)\s*ms,\s*"
    r"max\s+(?P<max>\d+(?:\.\d+)?)\s*ms\s*\((?P<samples>\d+)\s+samples?\)\s*$"
)

# Matches optional HALO_SMOKE_RAW=1 lines, e.g.:
#     raw summon → wheel on screen: 40.2 42.1 68.0
SMOKE_RAW_RE = re.compile(
    r"^\s*raw\s+(?P<label>.+?):\s*(?P<values>\d+(?:\.\d+)?(?:\s+\d+(?:\.\d+)?)*)\s*$"
)


def percentile(sorted_values: Sequence[float], pct: float) -> float:
    """Linear-interpolated percentile over a non-empty sorted sequence."""
    if not sorted_values:
        raise ValueError("percentile requires at least one sample")
    if len(sorted_values) == 1:
        return float(sorted_values[0])
    rank = (len(sorted_values) - 1) * (pct / 100.0)
    lo = math.floor(rank)
    hi = math.ceil(rank)
    if lo == hi:
        return float(sorted_values[lo])
    frac = rank - lo
    return float(sorted_values[lo] + (sorted_values[hi] - sorted_values[lo]) * frac)


def summarize_samples(name: str, values: Sequence[float]) -> dict[str, float | int | str]:
    ordered = sorted(float(v) for v in values)
    return {
        "name": name,
        "count": len(ordered),
        "min_ms": round(ordered[0], 4),
        "median_ms": round(float(statistics.median(ordered)), 4),
        "p95_ms": round(percentile(ordered, 95.0), 4),
        "max_ms": round(ordered[-1], 4),
    }


def parse_lines(lines: Iterable[str]) -> tuple[dict[str, list[float]], list[dict[str, float | int | str]]]:
    """Parse `[perf]` timing lines and optional smoke latency summary lines."""
    metrics: dict[str, list[float]] = defaultdict(list)
    smoke_order: list[str] = []
    smoke_by_label: dict[str, dict[str, float | int | str]] = {}
    smoke_raw_values: dict[str, list[float]] = defaultdict(list)

    for raw_line in lines:
        line = raw_line.rstrip("\r\n")
        if "[perf]" in line:
            match = PERF_LINE_RE.search(line)
            if match:
                name = match.group("name").strip()
                if name == "event" or name.startswith("event "):
                    continue
                if name.endswith(" took"):
                    name = name[:-5].strip()
                if name:
                    metrics[name].append(float(match.group("ms")))
            continue

        smoke_match = SMOKE_SUMMARY_RE.match(line)
        if smoke_match:
            label = smoke_match.group("label").strip()
            if label not in smoke_by_label:
                smoke_order.append(label)
            entry = smoke_by_label.get(label, {"label": label})
            if label not in smoke_raw_values:
                entry.update(
                    {
                        "label": label,
                        "samples": int(smoke_match.group("samples")),
                        "median_ms": float(smoke_match.group("median")),
                        "max_ms": float(smoke_match.group("max")),
                    }
                )
            smoke_by_label[label] = entry
            continue

        raw_match = SMOKE_RAW_RE.match(line)
        if raw_match:
            label = raw_match.group("label").strip()
            vals = [float(token) for token in raw_match.group("values").split()]
            if label not in smoke_by_label:
                smoke_order.append(label)
            smoke_by_label.setdefault(label, {"label": label})
            smoke_raw_values[label].extend(vals)

    for label, vals in smoke_raw_values.items():
        if not vals:
            continue
        ordered = sorted(vals)
        entry = smoke_by_label[label]
        entry["label"] = label
        entry["samples"] = len(ordered)
        entry["min_ms"] = round(ordered[0], 4)
        entry["median_ms"] = round(float(statistics.median(ordered)), 4)
        entry["p95_ms"] = round(percentile(ordered, 95.0), 4)
        entry["max_ms"] = round(ordered[-1], 4)

    smoke_rows = [smoke_by_label[label] for label in smoke_order]
    return dict(metrics), smoke_rows


def build_report(
    metrics: dict[str, list[float]],
    smoke_rows: Sequence[dict[str, float | int | str]],
    sort_by: str = "name",
) -> dict[str, object]:
    summaries = [summarize_samples(name, vals) for name, vals in metrics.items() if vals]
    if sort_by == "name":
        summaries.sort(key=lambda row: str(row["name"]).lower())
    elif sort_by == "count":
        summaries.sort(key=lambda row: (-int(row["count"]), str(row["name"]).lower()))
    else:
        key_name = f"{sort_by}_ms"
        summaries.sort(key=lambda row: (-float(row[key_name]), str(row["name"]).lower()))
    return {
        "metrics": summaries,
        "smoke": list(smoke_rows),
    }


def _format_markdown_table(
    headers: Sequence[str],
    rows: Sequence[Sequence[str]],
    right_align: Sequence[bool],
) -> str:
    widths = [len(h) for h in headers]
    for row in rows:
        for idx, cell in enumerate(row):
            widths[idx] = max(widths[idx], len(cell))

    def fmt_row(cells: Sequence[str]) -> str:
        parts = []
        for idx, cell in enumerate(cells):
            w = widths[idx]
            parts.append(cell.rjust(w) if right_align[idx] else cell.ljust(w))
        return "| " + " | ".join(parts) + " |"

    sep_parts = []
    for idx, w in enumerate(widths):
        bar = "-" * max(3, w - 1)
        sep_parts.append((bar + ":") if right_align[idx] else (":" + bar))
    separator = "| " + " | ".join(sep_parts) + " |"

    out = [fmt_row(headers), separator]
    out.extend(fmt_row(row) for row in rows)
    return "\n".join(out)


def format_report_text(report: dict[str, object]) -> str:
    sections: list[str] = []
    metric_rows = report.get("metrics", [])
    smoke_rows = report.get("smoke", [])

    if metric_rows:
        headers = ["Metric", "Count", "Min (ms)", "Median (ms)", "P95 (ms)", "Max (ms)"]
        rows = [
            [
                str(r["name"]),
                str(r["count"]),
                f"{float(r['min_ms']):.2f}",
                f"{float(r['median_ms']):.2f}",
                f"{float(r['p95_ms']):.2f}",
                f"{float(r['max_ms']):.2f}",
            ]
            for r in metric_rows  # type: ignore[union-attr]
        ]
        sections.append(
            _format_markdown_table(headers, rows, [False, True, True, True, True, True])
        )
    else:
        sections.append("No [perf] timing entries found.")

    if smoke_rows:
        has_p95 = any("p95_ms" in r for r in smoke_rows)  # type: ignore[union-attr]
        if has_p95:
            headers = ["Smoke Metric", "Samples", "Min (ms)", "Median (ms)", "P95 (ms)", "Max (ms)"]
            rows = [
                [
                    str(r["label"]),
                    str(r["samples"]),
                    f"{float(r['min_ms']):.2f}" if "min_ms" in r else "-",
                    f"{float(r['median_ms']):.2f}",
                    f"{float(r['p95_ms']):.2f}" if "p95_ms" in r else "-",
                    f"{float(r['max_ms']):.2f}",
                ]
                for r in smoke_rows  # type: ignore[union-attr]
            ]
            align = [False, True, True, True, True, True]
        else:
            headers = ["Smoke Metric", "Samples", "Median (ms)", "Max (ms)"]
            rows = [
                [
                    str(r["label"]),
                    str(r["samples"]),
                    f"{float(r['median_ms']):.2f}",
                    f"{float(r['max_ms']):.2f}",
                ]
                for r in smoke_rows  # type: ignore[union-attr]
            ]
            align = [False, True, True, True]
        sections.append("\n".join(["Smoke Summary:", _format_markdown_table(headers, rows, align)]))

    return "\n\n".join(sections)


def run_self_test() -> None:
    sample = """
2026-06-15T08:30:00.001Z [INFO ] [perf] event process.start
2026-06-15T08:30:00.002Z [INFO ] [lifecycle] Registered hotkey ⌃⌘J
2026-06-15T08:30:00.010Z [INFO ] [perf] refreshSlots 10.00 ms
2026-06-15T08:30:00.020Z [INFO ] [perf] refreshSlots 20.00 ms
2026-06-15T08:30:00.030Z [INFO ] [perf] refreshSlots 30.00 ms
2026-06-15T08:30:00.040Z [INFO ] [perf] refreshSlots 40.00 ms
2026-06-15T08:30:00.050Z [INFO ] [perf] refreshSlots 50.00 ms
2026-06-15T08:30:00.060Z [INFO ] [perf] DCE.extract 2.50 ms
2026-06-15T08:30:00.070Z [DEBUG] [perf] DCE.extract took 7.50ms
2026-06-15T08:30:00.080Z [INFO ] [perf] Studio.botanicalWheel 1.25 ms
2026-06-15T08:30:00.090Z [INFO ] [perf] event first.frame 12.00 ms
summon → wheel on screen: median 42 ms, max 68 ms (6 samples)
  raw summon → wheel on screen: 35.0 40.0 42.0 44.0 50.0 68.4
  raw Tab → ALL on screen: 51.2 59.8
Tab → ALL on screen: median 55 ms, max 60 ms (2 samples)
commit → app frontmost: median 110 ms, max 190 ms (5 samples)
PASS
""".strip().splitlines()

    metrics, smoke = parse_lines(sample)
    assert set(metrics.keys()) == {"refreshSlots", "DCE.extract", "Studio.botanicalWheel"}, metrics
    assert metrics["refreshSlots"] == [10.0, 20.0, 30.0, 40.0, 50.0]
    assert metrics["DCE.extract"] == [2.5, 7.5]
    assert metrics["Studio.botanicalWheel"] == [1.25]

    report = build_report(metrics, smoke, sort_by="name")
    rows_by_name = {r["name"]: r for r in report["metrics"]}  # type: ignore[index]

    rs = rows_by_name["refreshSlots"]
    assert rs["count"] == 5
    assert math.isclose(rs["min_ms"], 10.0)
    assert math.isclose(rs["median_ms"], 30.0)
    assert math.isclose(rs["p95_ms"], 48.0)  # 4 * 0.95 = 3.8 -> 40 + 0.8 * 10 = 48.0
    assert math.isclose(rs["max_ms"], 50.0)

    dce = rows_by_name["DCE.extract"]
    assert dce["count"] == 2
    assert math.isclose(dce["min_ms"], 2.5)
    assert math.isclose(dce["median_ms"], 5.0)
    assert math.isclose(dce["p95_ms"], 7.25)
    assert math.isclose(dce["max_ms"], 7.5)

    single = rows_by_name["Studio.botanicalWheel"]
    assert single["count"] == 1
    assert math.isclose(single["min_ms"], 1.25)
    assert math.isclose(single["median_ms"], 1.25)
    assert math.isclose(single["p95_ms"], 1.25)
    assert math.isclose(single["max_ms"], 1.25)

    assert len(smoke) == 3, smoke
    assert smoke[0]["label"] == "summon → wheel on screen"
    assert smoke[0]["samples"] == 6
    assert math.isclose(float(smoke[0]["median_ms"]), 43.0)
    assert math.isclose(float(smoke[0]["max_ms"]), 68.4)
    assert math.isclose(float(smoke[0]["min_ms"]), 35.0)
    assert "p95_ms" in smoke[0]
    # Raw-before-summary order must also preserve exact raw median/max across multiple metrics.
    assert smoke[1]["label"] == "Tab → ALL on screen"
    assert smoke[1]["samples"] == 2
    assert math.isclose(float(smoke[1]["median_ms"]), 55.5)
    assert math.isclose(float(smoke[1]["max_ms"]), 59.8)
    assert math.isclose(float(smoke[1]["min_ms"]), 51.2)
    assert smoke[2]["label"] == "commit → app frontmost"
    assert math.isclose(float(smoke[2]["median_ms"]), 110.0)

    # Sort by p95 descending puts refreshSlots first.
    by_p95 = build_report(metrics, smoke, sort_by="p95")["metrics"]
    assert [r["name"] for r in by_p95] == ["refreshSlots", "DCE.extract", "Studio.botanicalWheel"]  # type: ignore[union-attr]

    # Rendered text and JSON must be well-formed.
    rendered = format_report_text(report)
    assert "| Metric" in rendered
    assert "refreshSlots" in rendered
    assert "Smoke Summary:" in rendered
    assert "summon → wheel on screen" in rendered

    encoded = json.dumps(report, ensure_ascii=False)
    decoded = json.loads(encoded)
    assert len(decoded["metrics"]) == 3
    assert len(decoded["smoke"]) == 3

    # Multi-run / multi-raw-line aggregation must combine samples across runs.
    multi_run = """
summon → wheel on screen: median 40 ms, max 68 ms (3 samples)
  raw summon → wheel on screen: 35.0 40.0 68.0
  raw Tab → ALL on screen: 50.0 60.0
summon → wheel on screen: median 50 ms, max 60 ms (3 samples)
  raw summon → wheel on screen: 44.0 50.0 60.0
  raw Tab → ALL on screen: 70.0
Tab → ALL on screen: median 70 ms, max 70 ms (1 sample)
""".strip().splitlines()
    _, multi_smoke = parse_lines(multi_run)
    assert len(multi_smoke) == 2, multi_smoke
    assert multi_smoke[0]["label"] == "summon → wheel on screen"
    assert multi_smoke[0]["samples"] == 6
    assert math.isclose(float(multi_smoke[0]["min_ms"]), 35.0)
    assert math.isclose(float(multi_smoke[0]["median_ms"]), 47.0)
    assert math.isclose(float(multi_smoke[0]["p95_ms"]), 66.0)
    assert math.isclose(float(multi_smoke[0]["max_ms"]), 68.0)
    assert multi_smoke[1]["label"] == "Tab → ALL on screen"
    assert multi_smoke[1]["samples"] == 3
    assert math.isclose(float(multi_smoke[1]["min_ms"]), 50.0)
    assert math.isclose(float(multi_smoke[1]["median_ms"]), 60.0)
    assert math.isclose(float(multi_smoke[1]["p95_ms"]), 69.0)
    assert math.isclose(float(multi_smoke[1]["max_ms"]), 70.0)

    # Empty input handled gracefully.
    empty_metrics, empty_smoke = parse_lines(["2026-06-15T08:30:00Z [INFO ] [lifecycle] hello"])
    assert empty_metrics == {}
    assert empty_smoke == []
    assert "No [perf] timing entries found." in format_report_text(build_report(empty_metrics, empty_smoke))

    print("parse_perf_log.py self-test OK")


def _read_lines(paths: Sequence[str], smoke_output: str | None) -> list[str]:
    lines: list[str] = []
    if not paths and not smoke_output:
        lines.extend(sys.stdin.read().splitlines())
        return lines

    for path in paths:
        if path == "-":
            lines.extend(sys.stdin.read().splitlines())
        else:
            with open(path, "r", encoding="utf-8", errors="replace") as fh:
                lines.extend(fh.read().splitlines())

    if smoke_output:
        with open(smoke_output, "r", encoding="utf-8", errors="replace") as fh:
            lines.extend(fh.read().splitlines())
    return lines


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Parse Halo [perf] logs and optional smoke summary lines."
    )
    parser.add_argument(
        "files",
        nargs="*",
        help="Input log file(s) to parse (reads stdin if omitted, or '-' for stdin).",
    )
    parser.add_argument(
        "--smoke-output",
        metavar="PATH",
        help="Optional file containing scripts/smoke.sh output for smoke latency summary.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON instead of an aligned Markdown table.",
    )
    parser.add_argument(
        "--sort",
        choices=("name", "count", "min", "median", "p95", "max"),
        default="name",
        help="Sort order for [perf] metrics (default: name).",
    )
    parser.add_argument(
        "--self-test",
        action="store_true",
        help="Run built-in unit assertions and exit.",
    )
    args = parser.parse_args(argv)

    if args.self_test:
        run_self_test()
        return 0

    try:
        lines = _read_lines(args.files, args.smoke_output)
    except OSError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    metrics, smoke = parse_lines(lines)
    report = build_report(metrics, smoke, sort_by=args.sort)
    if args.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    else:
        print(format_report_text(report))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
