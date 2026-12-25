#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

FAILED=0

pass() {
    echo "[PASS] $1"
}

fail() {
    echo "[FAIL] $1" >&2
    FAILED=1
}

# 1. plutil -lint on Localizable.strings
EN_STRINGS="Resources/en.lproj/Localizable.strings"
ZH_STRINGS="Resources/zh-Hans.lproj/Localizable.strings"

if plutil -lint "$EN_STRINGS" "$ZH_STRINGS" >/dev/null 2>&1; then
    pass "plutil -lint ($EN_STRINGS, $ZH_STRINGS)"
else
    fail "plutil -lint failed:"
    plutil -lint "$EN_STRINGS" "$ZH_STRINGS" >&2 || true
fi

# 2. Localizable.strings parity (0 duplicates, 100% key parity, 100% placeholder parity)
if python3 - "$EN_STRINGS" "$ZH_STRINGS" <<'PY'
import pathlib
import re
import sys

en_path, zh_path = sys.argv[1], sys.argv[2]

def parse_strings(path):
    text = pathlib.Path(path).read_text(encoding="utf-8")
    i, n = 0, len(text)
    entries = []

    def read_quoted(pos):
        assert text[pos] == '"'
        pos += 1
        out = []
        while pos < n:
            ch = text[pos]
            if ch == "\\" and pos + 1 < n:
                out.append(ch + text[pos + 1])
                pos += 2
            elif ch == '"':
                return "".join(out), pos + 1
            else:
                out.append(ch)
                pos += 1
        raise ValueError(f"{path}: unterminated string literal")

    while i < n:
        ch = text[i]
        if ch.isspace():
            i += 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end == -1:
                raise ValueError(f"{path}: unterminated block comment")
            i = end + 2
        elif text.startswith("//", i):
            end = text.find("\n", i + 2)
            i = n if end == -1 else end + 1
        elif ch == '"':
            line = text.count("\n", 0, i) + 1
            key, i = read_quoted(i)
            while i < n and text[i].isspace():
                i += 1
            if i >= n or text[i] != "=":
                raise ValueError(f"{path}:{line}: expected '=' after key {key!r}")
            i += 1
            while i < n and text[i].isspace():
                i += 1
            val, i = read_quoted(i)
            while i < n and text[i].isspace():
                i += 1
            if i >= n or text[i] != ";":
                raise ValueError(f"{path}:{line}: expected ';' after value for key {key!r}")
            i += 1
            entries.append((line, key, val))
        else:
            line = text.count("\n", 0, i) + 1
            raise ValueError(f"{path}:{line}: unexpected character {ch!r}")
    return entries

# printf / NSString format placeholder matcher (excludes literal %%)
FMT_RE = re.compile(
    r"%(?:%|(?:(?P<pos>\d+)\$)?(?P<spec>[-+ #0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|L|z|t|j)?[@dDuUxXoOfeEgGcCsSpPaAF]))"
)

def extract_placeholders(value):
    specs = []
    implicit_pos = 1
    for m in FMT_RE.finditer(value):
        if m.group(0) == "%%":
            continue
        pos = int(m.group("pos")) if m.group("pos") else implicit_pos
        implicit_pos += 1
        specs.append((pos, "%" + m.group("spec")))
    return sorted(specs)

errors = []
parsed = {}
for path in (en_path, zh_path):
    entries = parse_strings(path)
    seen = {}
    for line, key, val in entries:
        if key in seen:
            errors.append(f"{path}:{line}: duplicate key {key!r} (first seen at line {seen[key][0]})")
        else:
            seen[key] = (line, val)
    parsed[path] = seen

en_map = parsed[en_path]
zh_map = parsed[zh_path]

for k in sorted(set(en_map) - set(zh_map)):
    errors.append(f"{zh_path}: missing key {k!r} (defined at {en_path}:{en_map[k][0]})")
for k in sorted(set(zh_map) - set(en_map)):
    errors.append(f"{en_path}: missing key {k!r} (defined at {zh_path}:{zh_map[k][0]})")

for k in sorted(set(en_map) & set(zh_map)):
    en_line, en_val = en_map[k]
    zh_line, zh_val = zh_map[k]
    en_ph = extract_placeholders(en_val)
    zh_ph = extract_placeholders(zh_val)
    if en_ph != zh_ph:
        errors.append(
            f"placeholder mismatch for key {k!r}: "
            f"{en_path}:{en_line} has {en_ph}, {zh_path}:{zh_line} has {zh_ph}"
        )

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)

print(f"checked {len(en_map)} keys in en & zh-Hans (0 duplicates, 100% key & placeholder parity)")
PY
then
    pass "Localizable.strings parity (keys, duplicates, format placeholders)"
else
    fail "Localizable.strings parity check failed"
fi

# 3. Sources/HaloCore/ UI & Carbon/AX import guard
if python3 - <<'PY'
import pathlib
import re
import sys

FORBIDDEN = {"AppKit", "SwiftUI", "Carbon", "ApplicationServices"}
# Legacy allowlist: only these 3 pre-existing files may import AppKit.
LEGACY_APPKIT_ALLOWLIST = {
    "Sources/HaloCore/SoundEffects.swift",
    "Sources/HaloCore/DominantColorExtractor.swift",
    "Sources/HaloCore/WhitelistSuggestions.swift",
}

IMPORT_RE = re.compile(
    r"^\s*(?:@[A-Za-z_][A-Za-z0-9_]*\s+)*(?:(?:public|internal|fileprivate|private|package)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_][A-Za-z0-9_]*)"
)

def strip_comments(source):
    # Remove /* ... */ (handling nesting) and // ... while preserving line counts.
    out = []
    i, n = 0, len(source)
    depth = 0
    in_string = False
    in_multiline = False
    while i < n:
        ch = source[i]
        if depth > 0:
            if source.startswith("/*", i):
                depth += 1
                i += 2
            elif source.startswith("*/", i):
                depth -= 1
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_multiline:
            if source.startswith('"""', i):
                in_multiline = False
                i += 3
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_string:
            if ch == "\\" and i + 1 < n:
                i += 2
            elif ch == '"':
                in_string = False
                i += 1
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        else:
            if source.startswith("/*", i):
                depth = 1
                i += 2
            elif source.startswith("//", i):
                end = source.find("\n", i + 2)
                if end == -1:
                    break
                out.append("\n")
                i = end + 1
            elif source.startswith('"""', i):
                in_multiline = True
                i += 3
            elif ch == '"':
                in_string = True
                i += 1
            else:
                out.append(ch)
                i += 1
    return "".join(out)

violations = []
core_root = pathlib.Path("Sources/HaloCore")
for swift_file in sorted(core_root.rglob("*.swift")):
    rel = swift_file.as_posix()
    cleaned = strip_comments(swift_file.read_text(encoding="utf-8"))
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        m = IMPORT_RE.match(line)
        if not m:
            continue
        module = m.group(1)
        if module not in FORBIDDEN:
            continue
        if module == "AppKit" and rel in LEGACY_APPKIT_ALLOWLIST:
            continue
        violations.append(f"{rel}:{lineno}: forbidden import '{module}' in HaloCore")

if violations:
    for v in violations:
        print(v, file=sys.stderr)
    sys.exit(1)

print("HaloCore import guard clean (3 legacy AppKit files allowed, 0 new violations)")
PY
then
    pass "Sources/HaloCore/ import guard"
else
    fail "Sources/HaloCore/ import guard failed"
fi

# 4. git diff --check (no trailing whitespace or conflict markers)
DIFF_ERR=0
if ! git diff --check; then
    DIFF_ERR=1
fi
if ! git diff --cached --check; then
    DIFF_ERR=1
fi
if [ "$DIFF_ERR" -eq 0 ]; then
    pass "git diff --check (no trailing whitespace or conflict markers)"
else
    fail "git diff --check found whitespace or conflict marker issues"
fi

if [ "$FAILED" -ne 0 ]; then
    exit 1
fi

echo "All Halo invariants passed."
