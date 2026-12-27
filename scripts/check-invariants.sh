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

# Reuse exact .strings key extractor with unclosed-comment guards and Unicode escapes
keys = []
i, n = 0, len(text)
def read_quoted(pos):
    pos += 1
    out = []
    while pos < n:
        ch = text[pos]
        if ch == "\\" and pos + 1 < n:
            nxt = text[pos + 1]
            if nxt in ("U", "u") and pos + 6 <= n:
                hex_part = text[pos + 2:pos + 6]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    code = int(hex_part, 16)
                    if (
                        0xD800 <= code <= 0xDBFF
                        and pos + 12 <= n
                        and text[pos + 6] == "\\"
                        and text[pos + 7] in ("U", "u")
                    ):
                        low_hex = text[pos + 8:pos + 12]
                        if all(c in "0123456789abcdefABCDEF" for c in low_hex):
                            low = int(low_hex, 16)
                            if 0xDC00 <= low <= 0xDFFF:
                                out.append(chr(0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)))
                                pos += 12
                                continue
                    out.append(chr(code))
                    pos += 6
                    continue
            out.append({'"': '"', "\\": "\\", "n": "\n", "t": "\t", "r": "\r"}.get(nxt, nxt))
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
            elif text.startswith("/*", i):
                end = text.find("*/", i + 2)
                if end == -1:
                    raise ValueError(f"{en_path}: unterminated block comment")
                i = end + 2
            elif text.startswith("//", i):
                end = text.find("\n", i + 2)
                i = n if end == -1 else end + 1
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

# 7. Bare .onChange(of: guard (must use compatOnChange outside PlatformCompat.swift)
if python3 - <<'PY'
import pathlib
import re
import sys

ALLOWLIST = {"Sources/HaloUI/PlatformCompat.swift"}
ONCHANGE_RE = re.compile(r"\.onChange\s*\(\s*of\s*:")

def strip_comments_and_strings(source):
    out = []
    i, n = 0, len(source)
    depth = 0
    in_string = False
    in_multiline = False
    interp_stack = []  # list of (was_multiline, paren_depth)
    while i < n:
        ch = source[i]
        if depth > 0:
            if source.startswith("/*", i):
                depth += 1
                i += 2
            elif source.startswith("*/", i):
                depth -= 1
                if depth == 0:
                    out.append(" ")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_multiline:
            if source.startswith('"""', i):
                in_multiline = False
                out.append(" ")
                i += 3
            elif source.startswith(r"\(", i):
                interp_stack.append((True, 1))
                in_multiline = False
                out.append(" (")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_string:
            if source.startswith(r"\(", i):
                interp_stack.append((False, 1))
                in_string = False
                out.append(" (")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            elif ch == '"':
                in_string = False
                out.append(" ")
                i += 1
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        else:
            if source.startswith("/*", i):
                depth = 1
                out.append(" ")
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
            elif ch == "(" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                interp_stack[-1] = (was_multi, pdepth + 1)
                out.append(ch)
                i += 1
            elif ch == ")" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                pdepth -= 1
                out.append(ch)
                if pdepth == 0:
                    interp_stack.pop()
                    if was_multi:
                        in_multiline = True
                    else:
                        in_string = True
                else:
                    interp_stack[-1] = (was_multi, pdepth)
                i += 1
            else:
                out.append(ch)
                i += 1
    return "".join(out)

violations = []
checked = 0
for swift_file in sorted(pathlib.Path("Sources").rglob("*.swift")):
    rel = swift_file.as_posix()
    if rel in ALLOWLIST:
        continue
    checked += 1
    cleaned = strip_comments_and_strings(swift_file.read_text(encoding="utf-8"))
    for m in ONCHANGE_RE.finditer(cleaned):
        lineno = cleaned.count("\n", 0, m.start()) + 1
        violations.append(
            f"{rel}:{lineno}: bare '.onChange(of:' outside PlatformCompat.swift (use .compatOnChange(of:))"
        )

if violations:
    for v in violations:
        print(v, file=sys.stderr)
    sys.exit(1)

print(f"checked {checked} Swift files for bare .onChange(of: (0 violations)")
PY
then
    pass "Bare .onChange(of: guard"
else
    fail "Bare .onChange(of: guard failed"
fi

# 8. On-device & Privacy boundary guard (no networking / browser / private-data frameworks or URLSession/openURL)
if python3 - <<'PY'
import pathlib
import re
import sys

FORBIDDEN_IMPORTS = {
    "Network",
    "CFNetwork",
    "WebKit",
    "CoreLocation",
    "Contacts",
    "Photos",
}

IMPORT_RE = re.compile(
    r"^\s*(?:@[A-Za-z_][A-Za-z0-9_]*\s+)*(?:(?:public|internal|fileprivate|private|package)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)
FORBIDDEN_TOKENS = [
    ("URLSession", re.compile(r"\bURLSession\b")),
    ("URLRequest", re.compile(r"\bURLRequest\b")),
    ("@Environment(\\.openURL)", re.compile(r"@Environment\s*\(\s*\\\.openURL\s*\)")),
]

def strip_comments_and_strings(source):
    out = []
    i, n = 0, len(source)
    depth = 0
    in_string = False
    in_multiline = False
    interp_stack = []
    while i < n:
        ch = source[i]
        if depth > 0:
            if source.startswith("/*", i):
                depth += 1
                i += 2
            elif source.startswith("*/", i):
                depth -= 1
                if depth == 0:
                    out.append(" ")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_multiline:
            if source.startswith('"""', i):
                in_multiline = False
                out.append(" ")
                i += 3
            elif source.startswith(r"\(", i):
                interp_stack.append((True, 1))
                in_multiline = False
                out.append(" (")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_string:
            if source.startswith(r"\(", i):
                interp_stack.append((False, 1))
                in_string = False
                out.append(" (")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            elif ch == '"':
                in_string = False
                out.append(" ")
                i += 1
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        else:
            if source.startswith("/*", i):
                depth = 1
                out.append(" ")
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
            elif ch == "(" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                interp_stack[-1] = (was_multi, pdepth + 1)
                out.append(ch)
                i += 1
            elif ch == ")" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                pdepth -= 1
                out.append(ch)
                if pdepth == 0:
                    interp_stack.pop()
                    if was_multi:
                        in_multiline = True
                    else:
                        in_string = True
                else:
                    interp_stack[-1] = (was_multi, pdepth)
                i += 1
            else:
                out.append(ch)
                i += 1
    return "".join(out)

violations = []
checked = 0
for swift_file in sorted(pathlib.Path("Sources").rglob("*.swift")):
    rel = swift_file.as_posix()
    checked += 1
    cleaned = strip_comments_and_strings(swift_file.read_text(encoding="utf-8"))
    for m in IMPORT_RE.finditer(cleaned):
        if m.group(1) in FORBIDDEN_IMPORTS:
            lineno = cleaned.count("\n", 0, m.start()) + 1
            violations.append(f"{rel}:{lineno}: forbidden privacy/network import '{m.group(1)}'")
    for label, pat in FORBIDDEN_TOKENS:
        for m in pat.finditer(cleaned):
            lineno = cleaned.count("\n", 0, m.start()) + 1
            violations.append(f"{rel}:{lineno}: forbidden on-device boundary token '{label}'")

if violations:
    for v in violations:
        print(v, file=sys.stderr)
    sys.exit(1)

print(f"checked {checked} Swift files for on-device & privacy boundary (0 violations)")
PY
then
    pass "On-device & Privacy boundary guard"
else
    fail "On-device & Privacy boundary guard failed"
fi

# 9. PermissionFlow & AX allowlist guard
if python3 - <<'PY'
import pathlib
import re
import sys

PERMISSION_FLOW_ALLOWLIST = {"Sources/HaloApp/AccessibilityGuide.swift"}
AX_ALLOWLIST = {
    "Sources/HaloUI/AXPermissionGate.swift",
    "Sources/HaloUI/FullScreenToggler.swift",
    "Sources/HaloUI/WindowSwitcherRuntime.swift",
}

IMPORT_RE = re.compile(
    r"^\s*(?:@[A-Za-z_][A-Za-z0-9_]*\s+)*(?:(?:public|internal|fileprivate|private|package)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)
AX_SYMBOL_RE = re.compile(r"\b(AXUIElement[A-Za-z0-9_]*|AXIsProcessTrusted[A-Za-z0-9_]*)\b")

def strip_comments_and_strings(source):
    out = []
    i, n = 0, len(source)
    depth = 0
    in_string = False
    in_multiline = False
    interp_stack = []
    while i < n:
        ch = source[i]
        if depth > 0:
            if source.startswith("/*", i):
                depth += 1
                i += 2
            elif source.startswith("*/", i):
                depth -= 1
                if depth == 0:
                    out.append(" ")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_multiline:
            if source.startswith('"""', i):
                in_multiline = False
                out.append(" ")
                i += 3
            elif source.startswith(r"\(", i):
                interp_stack.append((True, 1))
                in_multiline = False
                out.append(" (")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif in_string:
            if source.startswith(r"\(", i):
                interp_stack.append((False, 1))
                in_string = False
                out.append(" (")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    out.append("\n")
                i += 2
            elif ch == '"':
                in_string = False
                out.append(" ")
                i += 1
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        else:
            if source.startswith("/*", i):
                depth = 1
                out.append(" ")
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
            elif ch == "(" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                interp_stack[-1] = (was_multi, pdepth + 1)
                out.append(ch)
                i += 1
            elif ch == ")" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                pdepth -= 1
                out.append(ch)
                if pdepth == 0:
                    interp_stack.pop()
                    if was_multi:
                        in_multiline = True
                    else:
                        in_string = True
                else:
                    interp_stack[-1] = (was_multi, pdepth)
                i += 1
            else:
                out.append(ch)
                i += 1
    return "".join(out)

violations = []
checked = 0
for swift_file in sorted(pathlib.Path("Sources").rglob("*.swift")):
    rel = swift_file.as_posix()
    checked += 1
    cleaned = strip_comments_and_strings(swift_file.read_text(encoding="utf-8"))
    for m in IMPORT_RE.finditer(cleaned):
        mod = m.group(1)
        lineno = cleaned.count("\n", 0, m.start()) + 1
        if mod == "PermissionFlow" and rel not in PERMISSION_FLOW_ALLOWLIST:
            violations.append(
                f"{rel}:{lineno}: 'import PermissionFlow' only allowed in {sorted(PERMISSION_FLOW_ALLOWLIST)}"
            )
        if mod == "ApplicationServices" and rel not in AX_ALLOWLIST:
            violations.append(
                f"{rel}:{lineno}: 'import ApplicationServices' only allowed in {sorted(AX_ALLOWLIST)}"
            )
    if rel not in AX_ALLOWLIST:
        for ax_match in AX_SYMBOL_RE.finditer(cleaned):
            lineno = cleaned.count("\n", 0, ax_match.start()) + 1
            violations.append(
                f"{rel}:{lineno}: AX symbol '{ax_match.group(1)}' outside authorized AX allowlist"
            )

if violations:
    for v in violations:
        print(v, file=sys.stderr)
    sys.exit(1)

print(f"checked {checked} Swift files for PermissionFlow & AX allowlist (0 violations)")
PY
then
    pass "PermissionFlow & AX allowlist guard"
else
    fail "PermissionFlow & AX allowlist guard failed"
fi

# 10. macOS 13 deployment target & Info.plist / CHANGELOG.md version parity guard
INFO_PLIST="Resources/Info.plist"
PLIST_OK=1
if ! plutil -lint "$INFO_PLIST" >/dev/null 2>&1; then
    echo "plutil -lint failed for $INFO_PLIST:" >&2
    plutil -lint "$INFO_PLIST" >&2 || true
    PLIST_OK=0
fi

if [ "$PLIST_OK" -eq 1 ] && python3 - <<'PY'
import pathlib
import plistlib
import re
import sys

errors = []
expected_deploy = "13.0"

# Package.swift: .macOS(.v13)
pkg_text = pathlib.Path("Package.swift").read_text(encoding="utf-8")
pkg_match = re.search(r"\.macOS\(\.v(\d+)\)", pkg_text)
pkg_deploy = f"{pkg_match.group(1)}.0" if pkg_match else None
if pkg_deploy != expected_deploy:
    errors.append(f"Package.swift: expected .macOS(.v13), found {pkg_deploy!r}")

# Resources/Info.plist: LSMinimumSystemVersion == 13.0 and CFBundleShortVersionString
info = plistlib.loads(pathlib.Path("Resources/Info.plist").read_bytes())
plist_deploy = info.get("LSMinimumSystemVersion")
if plist_deploy != expected_deploy:
    errors.append(
        f"Resources/Info.plist: expected LSMinimumSystemVersion={expected_deploy!r}, found {plist_deploy!r}"
    )

# scripts/build-app.sh: DEPLOYMENT_TARGET="13.0"
build_sh = pathlib.Path("scripts/build-app.sh").read_text(encoding="utf-8")
build_match = re.search(r'^DEPLOYMENT_TARGET="([^"]+)"', build_sh, re.MULTILINE)
build_deploy = build_match.group(1) if build_match else None
if build_deploy != expected_deploy:
    errors.append(
        f"scripts/build-app.sh: expected DEPLOYMENT_TARGET={expected_deploy!r}, found {build_deploy!r}"
    )

# Makefile: -platform_version -Xlinker macos -Xlinker 13.0
makefile_text = pathlib.Path("Makefile").read_text(encoding="utf-8")
make_match = re.search(
    r"-platform_version\s+-Xlinker\s+macos\s+-Xlinker\s+([0-9]+(?:\.[0-9]+)*)",
    makefile_text,
)
make_deploy = make_match.group(1) if make_match else None
if make_deploy != expected_deploy:
    errors.append(
        f"Makefile: expected macOS deployment target {expected_deploy!r} in SDK_LINK_FLAGS, found {make_deploy!r}"
    )

# Resources/Info.plist CFBundleShortVersionString vs latest ## [X.Y.Z] in CHANGELOG.md
info_version = info.get("CFBundleShortVersionString")
changelog_text = pathlib.Path("CHANGELOG.md").read_text(encoding="utf-8")
cl_match = re.search(r"^##\s+\[(\d+\.\d+\.\d+)\]", changelog_text, re.MULTILINE)
changelog_version = cl_match.group(1) if cl_match else None
if not info_version or not changelog_version or info_version != changelog_version:
    errors.append(
        f"version mismatch: Resources/Info.plist CFBundleShortVersionString={info_version!r} "
        f"vs CHANGELOG.md latest release={changelog_version!r}"
    )

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)

print(
    f"deployment target aligned at macOS {expected_deploy} across Package.swift/Info.plist/build-app.sh/Makefile; "
    f"version {info_version} matches CHANGELOG.md"
)
PY
then
    pass "macOS 13 deployment target & Info.plist / CHANGELOG.md version parity guard"
else
    fail "macOS 13 deployment target & Info.plist / CHANGELOG.md version parity guard failed"
fi

# 11. Post-macOS 13.0 SF Symbol guard (must appear inside a matching #available / @available scope;
#     append `// halo-symbol-ignore` on the same source line to opt out a non-symbol dotted string literal)
if python3 - <<'PY'
import pathlib
import plistlib
import re
import sys

BASELINE_POST_MACOS13_SYMBOLS = {
    "photo.badge.plus": (14, 0),
    "drop.halffull": (14, 0),
}
CORE_GLYPHS_PLIST = pathlib.Path(
    "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist"
)
DOTTED_TOKEN_RE = re.compile(r"[A-Za-z0-9]+(?:\.[A-Za-z0-9]+)+")
IGNORE_COMMENT_RE = re.compile(r"\bhalo-symbol-ignore\b")

def parse_version_tuple(raw):
    parts = []
    for part in str(raw).split("."):
        if part.isdigit():
            parts.append(int(part))
        else:
            break
    if not parts:
        return ()
    return (parts[0], parts[1] if len(parts) > 1 else 0)

def format_version(ver):
    return f"{ver[0]}.{ver[1]}" if ver[1] else f"{ver[0]}"

def load_post_macos13_symbols():
    symbol_min_version = dict(BASELINE_POST_MACOS13_SYMBOLS)
    source_desc = "fallback baseline"
    if CORE_GLYPHS_PLIST.is_file():
        try:
            data = plistlib.loads(CORE_GLYPHS_PLIST.read_bytes())
            year_to_release = data.get("year_to_release", {})
            raw_symbols = data.get("symbols", {})
            if isinstance(year_to_release, dict) and isinstance(raw_symbols, dict):
                year_min_version = {}
                for year, releases in year_to_release.items():
                    if not isinstance(releases, dict):
                        continue
                    macos_ver = releases.get("macOS")
                    if macos_ver is None:
                        continue
                    ver_tuple = parse_version_tuple(macos_ver)
                    if ver_tuple and ver_tuple > (13, 0):
                        year_min_version[year] = ver_tuple
                loaded_any = False
                for name, year in raw_symbols.items():
                    if isinstance(name, str) and "." in name and year in year_min_version:
                        loaded_any = True
                        min_ver = year_min_version[year]
                        prev = symbol_min_version.get(name)
                        symbol_min_version[name] = min(prev, min_ver) if prev is not None else min_ver
                if loaded_any:
                    source_desc = "CoreGlyphs.bundle + baseline"
        except Exception as exc:
            print(
                f"warning: could not parse {CORE_GLYPHS_PLIST}: {exc}; using fallback baseline",
                file=sys.stderr,
            )
    return symbol_min_version, source_desc

POST_MACOS13_SYMBOL_MIN_VERSION, SYMBOL_SOURCE = load_post_macos13_symbols()
POST_MACOS13_SYMBOLS = set(POST_MACOS13_SYMBOL_MIN_VERSION)
# Match explicit macOS version clauses outside quoted message strings:
#   #available(macOS 13.3, *), #available(macOS 14, *), #available(macOS 14.2, *),
#   @available(macOS 14, *), @available(macOS, introduced: 14.2)
AVAIL_RE = re.compile(
    r"([#@])available\s*\(([^)\"']*(?:\bmacOS\s+(\d+)(?:\.(\d+))?(?:\.\d+)*\s*,|\bmacOS\s*,\s*introduced\s*:\s*(\d+)(?:\.(\d+))?(?:\.\d+)*)[^)\"']*)\)"
)

def strip_comments_keep_strings(source):
    out = []
    ignored_lines = set()
    lineno = 1
    i, n = 0, len(source)
    depth = 0
    in_string = False
    in_multiline = False
    interp_stack = []
    while i < n:
        ch = source[i]
        if depth > 0:
            if source.startswith("/*", i):
                depth += 1
                i += 2
            elif source.startswith("*/", i):
                depth -= 1
                if depth == 0:
                    out.append(" ")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                    lineno += 1
                i += 1
        elif in_multiline:
            if source.startswith('"""', i):
                in_multiline = False
                out.append('"""')
                i += 3
            elif source.startswith(r"\(", i):
                interp_stack.append((True, 1))
                in_multiline = False
                out.append(r"\(")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    lineno += 1
                out.append(source[i:i + 2])
                i += 2
            else:
                if ch == "\n":
                    lineno += 1
                out.append(ch)
                i += 1
        elif in_string:
            if source.startswith(r"\(", i):
                interp_stack.append((False, 1))
                in_string = False
                out.append(r"\(")
                i += 2
            elif ch == "\\" and i + 1 < n:
                if source[i + 1] == "\n":
                    lineno += 1
                out.append(source[i:i + 2])
                i += 2
            elif ch == '"':
                in_string = False
                out.append('"')
                i += 1
            else:
                if ch == "\n":
                    lineno += 1
                out.append(ch)
                i += 1
        else:
            if source.startswith("/*", i):
                depth = 1
                out.append(" ")
                i += 2
            elif source.startswith("//", i):
                end = source.find("\n", i + 2)
                comment = source[i + 2:] if end == -1 else source[i + 2:end]
                if IGNORE_COMMENT_RE.search(comment):
                    ignored_lines.add(lineno)
                if end == -1:
                    break
                out.append("\n")
                lineno += 1
                i = end + 1
            elif source.startswith('"""', i):
                in_multiline = True
                out.append('"""')
                i += 3
            elif ch == '"':
                in_string = True
                out.append('"')
                i += 1
            elif ch == "(" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                interp_stack[-1] = (was_multi, pdepth + 1)
                out.append(ch)
                i += 1
            elif ch == ")" and interp_stack:
                was_multi, pdepth = interp_stack[-1]
                pdepth -= 1
                out.append(ch)
                if pdepth == 0:
                    interp_stack.pop()
                    if was_multi:
                        in_multiline = True
                    else:
                        in_string = True
                else:
                    interp_stack[-1] = (was_multi, pdepth)
                i += 1
            else:
                if ch == "\n":
                    lineno += 1
                out.append(ch)
                i += 1
    return "".join(out), ignored_lines

def check_file(rel, source):
    cleaned, ignored_lines = strip_comments_keep_strings(source)
    if not (set(DOTTED_TOKEN_RE.findall(cleaned)) & POST_MACOS13_SYMBOLS):
        return []

    violations = []
    i, n = 0, len(cleaned)
    lineno = 1
    brace_depth = 0
    paren_depth = 0
    avail_block_depths = []      # (brace_depth, (major, minor)) of active `if #available` / `@available` blocks
    guard_avail_depths = []      # (brace_depth, (major, minor)) where a prior `guard #available` succeeded
    pending_if_avail = None      # (major, minor) waiting for `{` at paren_depth == 0
    pending_attr_avail = None    # (major, minor) on `@available` declaration (may have `{` or `= expr`)
    attr_saw_equals = False
    attr_saw_init_token = False
    in_guard_cond = False
    pending_guard_avail = None   # (brace_depth, (major, minor))
    in_guard_else = None         # (brace_depth, (major, minor))
    last_kw = ""
    # Stack for string interpolation: (was_multiline, start_line, buf, saved_paren_depth)
    string_stack = []

    def max_guarded_version():
        # Protected if an outer/current availability block, guard-cleared scope,
        # or single-line `@available(macOS X.Y+)` declaration is active.
        # Only a guard's own `else` branch isn't protected by THAT guard (which
        # hasn't been pushed onto `guard_avail_depths` yet); any outer active
        # `avail_block_depths` or `guard_avail_depths` still applies.
        best = (0, 0)
        for _, v in avail_block_depths:
            if v > best:
                best = v
        for _, v in guard_avail_depths:
            if v > best:
                best = v
        if pending_attr_avail is not None and pending_attr_avail > best:
            best = pending_attr_avail
        return best

    def check_literal(literal, start_line, end_line):
        if start_line in ignored_lines or end_line in ignored_lines:
            return
        required_ver = POST_MACOS13_SYMBOL_MIN_VERSION.get(literal)
        if required_ver is not None and max_guarded_version() < required_ver:
            ver_str = format_version(required_ver)
            violations.append(
                f'{rel}:{start_line}: unguarded macOS {ver_str}+ SF Symbol "{literal}" '
                f'(wrap in #available(macOS {ver_str}, *) or add // halo-symbol-ignore if not an SF Symbol)'
            )

    def scan_string_until_end_or_interp(is_multiline, start_line, buf):
        nonlocal i, lineno
        while i < n:
            if is_multiline and cleaned.startswith('"""', i):
                i += 3
                check_literal("".join(buf).strip(), start_line, lineno)
                return False
            if not is_multiline and cleaned[i] == '"':
                i += 1
                check_literal("".join(buf), start_line, lineno)
                return False
            if cleaned.startswith(r"\(", i):
                i += 2
                string_stack.append((is_multiline, start_line, buf, paren_depth))
                return True
            if cleaned[i] == "\\" and i + 1 < n:
                if cleaned[i + 1] == "\n":
                    lineno += 1
                buf.append(cleaned[i:i + 2])
                i += 2
            else:
                if cleaned[i] == "\n":
                    lineno += 1
                buf.append(cleaned[i])
                i += 1
        return False

    while i < n:
        ch = cleaned[i]
        if ch == "\n":
            lineno += 1
            if pending_attr_avail is not None and attr_saw_equals and attr_saw_init_token and paren_depth == 0:
                pending_attr_avail = None
                attr_saw_equals = False
                attr_saw_init_token = False
            i += 1
            continue

        # Multiline string literal
        if cleaned.startswith('"""', i):
            if pending_attr_avail is not None and attr_saw_equals:
                attr_saw_init_token = True
            start_line = lineno
            i += 3
            if scan_string_until_end_or_interp(True, start_line, []):
                paren_depth += 1
            continue

        # Single-line string literal
        if ch == '"':
            if pending_attr_avail is not None and attr_saw_equals:
                attr_saw_init_token = True
            start_line = lineno
            i += 1
            if scan_string_until_end_or_interp(False, start_line, []):
                paren_depth += 1
            continue

        if ch == "(":
            if pending_attr_avail is not None and attr_saw_equals:
                attr_saw_init_token = True
            paren_depth += 1
            i += 1
            continue

        if ch == ")":
            if string_stack and paren_depth == string_stack[-1][3] + 1:
                is_multiline, start_line, buf, saved_pdepth = string_stack.pop()
                paren_depth = saved_pdepth
                i += 1
                if scan_string_until_end_or_interp(is_multiline, start_line, buf):
                    paren_depth += 1
                continue
            paren_depth = max(0, paren_depth - 1)
            i += 1
            continue

        # #available / @available
        if ch in ("#", "@"):
            m = AVAIL_RE.match(cleaned, i)
            if m:
                kind = m.group(1)
                if m.group(3) is not None:
                    ver = (int(m.group(3)), int(m.group(4)) if m.group(4) is not None else 0)
                elif m.group(5) is not None:
                    ver = (int(m.group(5)), int(m.group(6)) if m.group(6) is not None else 0)
                else:
                    ver = (0, 0)
                if ver > (13, 0):
                    if kind == "#" and in_guard_cond:
                        prev_ver = pending_guard_avail[1] if pending_guard_avail is not None else (0, 0)
                        pending_guard_avail = (brace_depth, max(prev_ver, ver))
                    elif kind == "@":
                        if attr_saw_equals:
                            pending_attr_avail = ver
                        else:
                            pending_attr_avail = max(pending_attr_avail or (0, 0), ver)
                        attr_saw_equals = False
                        attr_saw_init_token = False
                    else:
                        pending_if_avail = max(pending_if_avail or (0, 0), ver)
                lineno += m.group(0).count("\n")
                i = m.end()
                continue

        # Identifiers / keywords
        if ch.isalpha() or ch == "_":
            j = i + 1
            while j < n and (cleaned[j].isalnum() or cleaned[j] == "_"):
                j += 1
            word = cleaned[i:j]
            if pending_attr_avail is not None and attr_saw_equals and paren_depth == 0 and word in (
                "func", "var", "let", "struct", "class", "enum",
                "extension", "protocol", "typealias", "actor", "import",
            ):
                pending_attr_avail = None
                attr_saw_equals = False
                attr_saw_init_token = False
            elif pending_attr_avail is not None and attr_saw_equals:
                attr_saw_init_token = True
            if word == "guard":
                in_guard_cond = True
                last_kw = word
            elif word == "else":
                last_kw = word
            elif word in ("if", "func", "var", "let", "struct", "class", "enum"):
                if word == "if":
                    in_guard_cond = False
                last_kw = word
            i = j
            continue

        if ch == "=" and pending_attr_avail is not None and paren_depth == 0:
            if not attr_saw_equals:
                attr_saw_equals = True
                attr_saw_init_token = False
            else:
                attr_saw_init_token = True
            i += 1
            continue

        if ch == "{":
            brace_depth += 1
            if paren_depth == 0:
                if in_guard_cond and last_kw == "else":
                    in_guard_cond = False
                    if pending_guard_avail is not None:
                        in_guard_else = (brace_depth, pending_guard_avail[1])
                        pending_guard_avail = None
                elif pending_if_avail is not None:
                    avail_block_depths.append((brace_depth, pending_if_avail))
                    pending_if_avail = None
                elif pending_attr_avail is not None:
                    avail_block_depths.append((brace_depth, pending_attr_avail))
                    pending_attr_avail = None
                    attr_saw_equals = False
                    attr_saw_init_token = False
            i += 1
            continue

        if ch == "}":
            if avail_block_depths and avail_block_depths[-1][0] == brace_depth:
                avail_block_depths.pop()
            if in_guard_else is not None and brace_depth == in_guard_else[0]:
                guard_avail_depths.append((brace_depth - 1, in_guard_else[1]))
                in_guard_else = None
            brace_depth = max(0, brace_depth - 1)
            while guard_avail_depths and guard_avail_depths[-1][0] > brace_depth:
                guard_avail_depths.pop()
            if paren_depth == 0:
                pending_if_avail = None
                pending_attr_avail = None
                attr_saw_equals = False
                attr_saw_init_token = False
                in_guard_cond = False
            i += 1
            continue

        if ch == ";":
            if paren_depth == 0:
                pending_if_avail = None
                pending_attr_avail = None
                attr_saw_equals = False
                attr_saw_init_token = False
                in_guard_cond = False
                pending_guard_avail = None
            i += 1
            continue

        if not ch.isspace() and pending_attr_avail is not None and attr_saw_equals:
            attr_saw_init_token = True
        i += 1

    return violations

violations = []
checked = 0
for swift_file in sorted(pathlib.Path("Sources").rglob("*.swift")):
    checked += 1
    violations.extend(check_file(swift_file.as_posix(), swift_file.read_text(encoding="utf-8")))

if violations:
    for v in violations:
        print(v, file=sys.stderr)
    sys.exit(1)

print(f"checked {checked} Swift files for unguarded post-macOS 13.0 SF Symbols ({len(POST_MACOS13_SYMBOLS)} symbols from {SYMBOL_SOURCE}; 0 violations)")
PY
then
    pass "Post-macOS 13.0 SF Symbol guard"
else
    fail "Post-macOS 13.0 SF Symbol guard failed"
fi

# 12. Missing NSLocalizedString key guard (every static NSLocalizedString("...", ...) key in Sources/ must exist in Localizable.strings)
if python3 - "$EN_STRINGS" <<'PY'
import pathlib
import sys

en_path = pathlib.Path(sys.argv[1])
text = en_path.read_text(encoding="utf-8")

def read_strings_quoted(source, pos):
    pos += 1
    out = []
    n = len(source)
    while pos < n:
        ch = source[pos]
        if ch == "\\" and pos + 1 < n:
            nxt = source[pos + 1]
            if nxt in ("U", "u") and pos + 6 <= n:
                hex_part = source[pos + 2:pos + 6]
                if all(c in "0123456789abcdefABCDEF" for c in hex_part):
                    code = int(hex_part, 16)
                    if (
                        0xD800 <= code <= 0xDBFF
                        and pos + 12 <= n
                        and source[pos + 6] == "\\"
                        and source[pos + 7] in ("U", "u")
                    ):
                        low_hex = source[pos + 8:pos + 12]
                        if all(c in "0123456789abcdefABCDEF" for c in low_hex):
                            low = int(low_hex, 16)
                            if 0xDC00 <= low <= 0xDFFF:
                                out.append(chr(0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)))
                                pos += 12
                                continue
                    out.append(chr(code))
                    pos += 6
                    continue
            out.append({'"': '"', "\\": "\\", "n": "\n", "t": "\t", "r": "\r"}.get(nxt, nxt))
            pos += 2
        elif ch == '"':
            return "".join(out), pos + 1
        else:
            out.append(ch)
            pos += 1
    raise ValueError(f"{en_path}: unterminated string literal")

en_keys = set()
i, n = 0, len(text)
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
        key, i = read_strings_quoted(text, i)
        while i < n and text[i] != ";":
            if text[i] == '"':
                _, i = read_strings_quoted(text, i)
            elif text.startswith("/*", i):
                end = text.find("*/", i + 2)
                if end == -1:
                    raise ValueError(f"{en_path}: unterminated block comment")
                i = end + 2
            elif text.startswith("//", i):
                end = text.find("\n", i + 2)
                i = n if end == -1 else end + 1
            else:
                i += 1
        i += 1
        en_keys.add(key)
    else:
        i += 1

def skip_ws_and_comments(source, pos, line):
    n = len(source)
    while pos < n:
        ch = source[pos]
        if ch.isspace():
            if ch == "\n":
                line += 1
            pos += 1
        elif source.startswith("//", pos):
            end = source.find("\n", pos + 2)
            if end == -1:
                return n, line
            line += 1
            pos = end + 1
        elif source.startswith("/*", pos):
            depth = 1
            pos += 2
            while pos < n and depth > 0:
                if source.startswith("/*", pos):
                    depth += 1
                    pos += 2
                elif source.startswith("*/", pos):
                    depth -= 1
                    pos += 2
                else:
                    if source[pos] == "\n":
                        line += 1
                    pos += 1
        else:
            break
    return pos, line

def read_static_swift_string(source, pos, start_line):
    # Reads a single-line non-interpolated Swift string literal (regular `"..."`
    # or extended/raw `#"..."#`, `##"..."##`, ...).
    # Returns (decoded_key, next_pos, next_line) or (None, pos, start_line) if interpolated/invalid.
    n = len(source)
    hashes = 0
    while pos < n and source[pos] == "#":
        hashes += 1
        pos += 1
    if pos >= n or source[pos] != '"' or source.startswith('"""', pos):
        return None, pos, start_line
    pos += 1
    close_delim = '"' + ("#" * hashes)
    escape_prefix = "\\" + ("#" * hashes)
    interp_open = escape_prefix + "("
    out = []
    line = start_line
    while pos < n:
        if source.startswith(interp_open, pos):
            return None, pos, line
        if source.startswith(escape_prefix, pos) and pos + len(escape_prefix) < n:
            esc_pos = pos + len(escape_prefix)
            nxt = source[esc_pos]
            if nxt == "u" and esc_pos + 1 < n and source[esc_pos + 1] == "{":
                end_brace = source.find("}", esc_pos + 2)
                if end_brace != -1:
                    hex_str = source[esc_pos + 2:end_brace]
                    try:
                        out.append(chr(int(hex_str, 16)))
                        pos = end_brace + 1
                        continue
                    except ValueError:
                        pass
            out.append({'"': '"', "\\": "\\", "n": "\n", "t": "\t", "r": "\r", "'": "'", "0": "\0"}.get(nxt, nxt))
            if nxt == "\n":
                line += 1
            pos = esc_pos + 1
        elif source.startswith(close_delim, pos):
            return "".join(out), pos + len(close_delim), line
        elif source[pos] == "\n":
            return None, pos, line
        else:
            out.append(source[pos])
            pos += 1
    return None, pos, line

def scan_nslocalized_calls(source):
    calls = []
    i, n = 0, len(source)
    lineno = 1
    comment_depth = 0
    in_string = False
    in_multiline = False
    raw_hashes = 0
    interp_stack = []  # (was_multiline, raw_hashes, paren_depth)

    while i < n:
        ch = source[i]
        if comment_depth > 0:
            if source.startswith("/*", i):
                comment_depth += 1
                i += 2
            elif source.startswith("*/", i):
                comment_depth -= 1
                i += 2
            else:
                if ch == "\n":
                    lineno += 1
                i += 1
        elif in_multiline:
            close_delim = '"""' + ("#" * raw_hashes)
            escape_prefix = "\\" + ("#" * raw_hashes)
            interp_open = escape_prefix + "("
            if source.startswith(close_delim, i):
                in_multiline = False
                raw_hashes = 0
                i += len(close_delim)
            elif source.startswith(interp_open, i):
                interp_stack.append((True, raw_hashes, 1))
                in_multiline = False
                raw_hashes = 0
                i += len(interp_open)
            elif source.startswith(escape_prefix, i) and i + len(escape_prefix) < n:
                if source[i + len(escape_prefix)] == "\n":
                    lineno += 1
                i += len(escape_prefix) + 1
            else:
                if ch == "\n":
                    lineno += 1
                i += 1
        elif in_string:
            close_delim = '"' + ("#" * raw_hashes)
            escape_prefix = "\\" + ("#" * raw_hashes)
            interp_open = escape_prefix + "("
            if source.startswith(interp_open, i):
                interp_stack.append((False, raw_hashes, 1))
                in_string = False
                raw_hashes = 0
                i += len(interp_open)
            elif source.startswith(escape_prefix, i) and i + len(escape_prefix) < n:
                if source[i + len(escape_prefix)] == "\n":
                    lineno += 1
                i += len(escape_prefix) + 1
            elif source.startswith(close_delim, i):
                in_string = False
                raw_hashes = 0
                i += len(close_delim)
            else:
                if ch == "\n":
                    lineno += 1
                i += 1
        else:
            if source.startswith("/*", i):
                comment_depth = 1
                i += 2
            elif source.startswith("//", i):
                end = source.find("\n", i + 2)
                if end == -1:
                    break
                lineno += 1
                i = end + 1
            elif ch == "#":
                j = i
                while j < n and source[j] == "#":
                    j += 1
                if source.startswith('"""', j):
                    in_multiline = True
                    raw_hashes = j - i
                    i = j + 3
                elif j < n and source[j] == '"':
                    in_string = True
                    raw_hashes = j - i
                    i = j + 1
                else:
                    i += 1
            elif source.startswith('"""', i):
                in_multiline = True
                raw_hashes = 0
                i += 3
            elif ch == '"':
                in_string = True
                raw_hashes = 0
                i += 1
            elif ch == "(" and interp_stack:
                was_multi, saved_hashes, pdepth = interp_stack[-1]
                interp_stack[-1] = (was_multi, saved_hashes, pdepth + 1)
                i += 1
            elif ch == ")" and interp_stack:
                was_multi, saved_hashes, pdepth = interp_stack[-1]
                pdepth -= 1
                if pdepth == 0:
                    interp_stack.pop()
                    raw_hashes = saved_hashes
                    if was_multi:
                        in_multiline = True
                    else:
                        in_string = True
                else:
                    interp_stack[-1] = (was_multi, saved_hashes, pdepth)
                i += 1
            elif ch.isalpha() or ch == "_":
                j = i + 1
                while j < n and (source[j].isalnum() or source[j] == "_"):
                    j += 1
                word = source[i:j]
                if word == "NSLocalizedString":
                    k, k_line = skip_ws_and_comments(source, j, lineno)
                    if k < n and source[k] == "(":
                        k, k_line = skip_ws_and_comments(source, k + 1, k_line)
                        if k < n and (source[k] == '"' or source[k] == "#"):
                            key, after_str, after_line = read_static_swift_string(source, k, k_line)
                            if key is not None:
                                m, _ = skip_ws_and_comments(source, after_str, after_line)
                                if m < n and source[m] == ",":
                                    calls.append((k_line, key))
                i = j
            else:
                if ch == "\n":
                    lineno += 1
                i += 1
    return calls

missing = []
checked_calls = 0
checked_files = 0
for swift_file in sorted(pathlib.Path("Sources").rglob("*.swift")):
    checked_files += 1
    rel = swift_file.as_posix()
    for line, key in scan_nslocalized_calls(swift_file.read_text(encoding="utf-8")):
        checked_calls += 1
        if key not in en_keys:
            missing.append(f"{rel}:{line}: NSLocalizedString key {key!r} missing from {en_path.as_posix()}")

if missing:
    for item in missing:
        print(item, file=sys.stderr)
    sys.exit(1)

print(f"checked {checked_calls} static NSLocalizedString calls across {checked_files} Swift files (0 missing keys)")
PY
then
    pass "Missing NSLocalizedString key guard"
else
    fail "Missing NSLocalizedString key guard failed"
fi

# 13. Scripts syntax & benchmark self-test guard
check_scripts_syntax_and_self_test() {
    local sh_count=0
    local sh_failed=0
    local sh_file
    while IFS= read -r sh_file; do
        if ! bash -n "$sh_file"; then
            sh_failed=1
        fi
        sh_count=$((sh_count + 1))
    done < <(find scripts -type f -name '*.sh' | LC_ALL=C sort)

    if [ "$sh_count" -eq 0 ]; then
        echo "no shell scripts found under scripts/" >&2
        return 1
    fi
    if [ "$sh_failed" -ne 0 ]; then
        return 1
    fi

    local py_count
    py_count="$(python3 -B - <<'PY'
import pathlib
import sys

py_files = [p for p in sorted(pathlib.Path("scripts").rglob("*.py")) if p.is_file()]
if not py_files:
    print("no python scripts found under scripts/", file=sys.stderr)
    sys.exit(1)

errors = []
for py_file in py_files:
    try:
        src = py_file.read_text(encoding="utf-8")
        compile(src, py_file.as_posix(), "exec")
    except SyntaxError as exc:
        errors.append(f"{py_file.as_posix()}:{exc.lineno}: {exc.msg}")

if errors:
    for err in errors:
        print(err, file=sys.stderr)
    sys.exit(1)

print(len(py_files))
PY
)" || return 1

    python3 -B scripts/bench/parse_perf_log.py --self-test >/dev/null || return 1
    echo "checked ${sh_count} shell scripts (bash -n), ${py_count} python scripts (compile), and parse_perf_log.py --self-test"
}

if check_scripts_syntax_and_self_test; then
    pass "Scripts syntax & benchmark self-test guard"
else
    fail "Scripts syntax & benchmark self-test guard failed"
fi

if [ "$FAILED" -ne 0 ]; then
    exit 1
fi

echo "All Halo invariants passed."
