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

# HaloCore stays platform-UI-free: no file may import these, no exceptions.
FORBIDDEN = {"AppKit", "SwiftUI", "Carbon", "ApplicationServices"}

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
        violations.append(f"{rel}:{lineno}: forbidden import '{module}' in HaloCore")

if violations:
    for v in violations:
        print(v, file=sys.stderr)
    sys.exit(1)

print("HaloCore import guard clean (0 AppKit/SwiftUI/Carbon/ApplicationServices imports)")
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

# 5. Broken local Markdown link guard across docs/ and top-level guides
if python3 - <<'PY'
import pathlib
import re
import sys
import urllib.parse

doc_files = [
    p for p in [
        pathlib.Path("README.md"),
        pathlib.Path("README_zh.md"),
        pathlib.Path("AGENTS.md"),
        pathlib.Path("CHANGELOG.md"),
    ]
    if p.exists()
] + sorted(pathlib.Path("docs").rglob("*.md"))

LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
INLINE_CODE_RE = re.compile(r"`+[^`\n]*`+")

broken = []
checked_links = 0

for doc in doc_files:
    fence_char = None
    fence_len = 0
    for lineno, line in enumerate(doc.read_text(encoding="utf-8").splitlines(), start=1):
        fm = FENCE_RE.match(line)
        if fm:
            marker = fm.group(1)
            rest = line[fm.end():]
            if fence_char is None:
                # Ignore single-line inline fenced snippets like ```foo```
                if marker not in rest:
                    fence_char = marker[0]
                    fence_len = len(marker)
                continue
            elif marker[0] == fence_char and len(marker) >= fence_len and rest.strip() == "":
                fence_char = None
                fence_len = 0
                continue
        if fence_char is not None:
            continue
        cleaned_line = INLINE_CODE_RE.sub("", line)
        for m in LINK_RE.finditer(cleaned_line):
            raw_target = m.group(1).strip()
            if (
                not raw_target
                or raw_target.startswith("#")
                or raw_target.startswith(("http://", "https://", "mailto:", "file://"))
            ):
                continue
            path_part = raw_target.split("#", 1)[0].split("?", 1)[0]
            path_part = urllib.parse.unquote(path_part)
            if not path_part:
                continue
            checked_links += 1
            resolved = (doc.parent / path_part).resolve()
            if not resolved.exists():
                broken.append(f"{doc.as_posix()}:{lineno}: broken link '{raw_target}'")

if broken:
    for item in broken:
        print(item, file=sys.stderr)
    sys.exit(1)

print(f"checked {checked_links} local links across {len(doc_files)} Markdown files (0 broken)")
PY
then
    pass "Local Markdown link guard"
else
    fail "Local Markdown link guard failed"
fi

# 6. Orphan Localizable.strings key guard (every key must be referenced in Sources/)
if python3 - "$EN_STRINGS" <<'PY'
import pathlib
import re
import sys

en_path = pathlib.Path(sys.argv[1])
text = en_path.read_text(encoding="utf-8")

# Reuse exact .strings key extractor with unclosed-comment guards
keys = []
i, n = 0, len(text)
def read_quoted(pos):
    pos += 1
    out = []
    while pos < n:
        ch = text[pos]
        if ch == "\\" and pos + 1 < n:
            nxt = text[pos + 1]
            out.append({'"': '"', "\\": "\\", "n": "\n", "t": "\t"}.get(nxt, nxt))
            pos += 2
        elif ch == '"':
            return "".join(out), pos + 1
        else:
            out.append(ch)
            pos += 1
    raise ValueError(f"{en_path}: unterminated string literal")

while i < n:
    ch = text[i]
    if ch.isspace():
        i += 1
    elif text.startswith("/*", i):
        end = text.find("*/", i + 2)
        if end == -1:
            raise ValueError(f"{en_path}: unterminated block comment")
        i = end + 2
    elif text.startswith("//", i):
        end = text.find("\n", i + 2)
        i = n if end == -1 else end + 1
    elif ch == '"':
        line = text.count("\n", 0, i) + 1
        key, i = read_quoted(i)
        while i < n and text[i] != ";":
            if text[i] == '"':
                _, i = read_quoted(i)
            else:
                i += 1
        i += 1
        keys.append((line, key))
    else:
        i += 1

def strip_swift_comments(source):
    out = []
    idx, length = 0, len(source)
    depth = 0
    in_string = False
    in_multiline = False
    while idx < length:
        ch = source[idx]
        if depth > 0:
            if source.startswith("/*", idx):
                depth += 1
                idx += 2
            elif source.startswith("*/", idx):
                depth -= 1
                idx += 2
            else:
                if ch == "\n":
                    out.append("\n")
                idx += 1
        elif in_multiline:
            if source.startswith('"""', idx):
                in_multiline = False
                out.append('"""')
                idx += 3
            elif ch == "\\" and idx + 1 < length:
                out.append(source[idx:idx + 2])
                idx += 2
            else:
                out.append(ch)
                idx += 1
        elif in_string:
            if ch == "\\" and idx + 1 < length:
                out.append(source[idx:idx + 2])
                idx += 2
            elif ch == '"':
                in_string = False
                out.append('"')
                idx += 1
            else:
                out.append(ch)
                idx += 1
        else:
            if source.startswith("/*", idx):
                depth = 1
                idx += 2
            elif source.startswith("//", idx):
                end = source.find("\n", idx + 2)
                if end == -1:
                    break
                out.append("\n")
                idx = end + 1
            elif source.startswith('"""', idx):
                in_multiline = True
                out.append('"""')
                idx += 3
            elif ch == '"':
                in_string = True
                out.append('"')
                idx += 1
            else:
                out.append(ch)
                idx += 1
    return "".join(out)

# Strip comments from all Swift sources so commented-out strings never hide orphans.
sources = [
    strip_swift_comments(swift_file.read_text(encoding="utf-8"))
    for swift_file in sorted(pathlib.Path("Sources").rglob("*.swift"))
]
corpus = "\n".join(sources)

def escape_swift(s):
    return (
        s.replace("\\", "\\\\")
         .replace('"', '\\"')
         .replace("\n", "\\n")
         .replace("\t", "\\t")
    )

# Placeholder matcher applied to raw keys BEFORE regex-escaping literal parts.
PLACEHOLDER_RE = re.compile(
    r"%(?:\d+\$)?(?:@|[-+ #0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|L|z|t|j)?[dDuUxXoOfeEgGcCsSpPaAF])"
)
# Matches Swift string interpolations including one level of nested parens, e.g. \(max(1, n)).
SWIFT_INTERP = r"\\\((?:[^()\n]|\([^()\n]*\))+\)"

orphans = []
for line, key in keys:
    needle = f'"{escape_swift(key)}"'
    if needle in corpus:
        continue
    if "%" in key:
        parts = PLACEHOLDER_RE.split(key)
        if len(parts) > 1:
            regex_body = SWIFT_INTERP.join(re.escape(escape_swift(part)) for part in parts)
            if re.search(f'"{regex_body}"', corpus):
                continue
    orphans.append(f"{en_path.as_posix()}:{line}: unused l10n key {key!r}")

if orphans:
    for item in orphans:
        print(item, file=sys.stderr)
    sys.exit(1)

print(f"checked {len(keys)} l10n keys against Sources/ (0 orphans)")
PY
then
    pass "Localizable.strings orphan-key guard"
else
    fail "Localizable.strings orphan-key guard failed"
fi

if [ "$FAILED" -ne 0 ]; then
    exit 1
fi

echo "All Halo invariants passed."
