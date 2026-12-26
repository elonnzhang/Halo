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

# 11. macOS 14+ SF Symbol guard (must appear inside an #available(macOS 14+) / @available(macOS 14+) scope)
if python3 - <<'PY'
import pathlib
import re
import sys

MACOS14_SYMBOLS = {"photo.badge.plus", "drop.halffull"}
# Match explicit macOS version clauses outside quoted message strings:
#   #available(macOS 14, *), #available(macOS 14.0, *),
#   @available(macOS 14, *), @available(macOS, introduced: 14.0)
AVAIL_RE = re.compile(
    r"([#@])available\s*\(([^)\"']*(?:\bmacOS\s+(\d+)(?:\.\d+)*\s*,|\bmacOS\s*,\s*introduced\s*:\s*(\d+)(?:\.\d+)*)[^)\"']*)\)"
)

def strip_comments_keep_strings(source):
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
                out.append('"""')
                i += 3
            elif source.startswith(r"\(", i):
                interp_stack.append((True, 1))
                in_multiline = False
                out.append(r"\(")
                i += 2
            elif ch == "\\" and i + 1 < n:
                out.append(source[i:i + 2])
                i += 2
            else:
                out.append(ch)
                i += 1
        elif in_string:
            if source.startswith(r"\(", i):
                interp_stack.append((False, 1))
                in_string = False
                out.append(r"\(")
                i += 2
            elif ch == "\\" and i + 1 < n:
                out.append(source[i:i + 2])
                i += 2
            elif ch == '"':
                in_string = False
                out.append('"')
                i += 1
            else:
                out.append(ch)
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
                out.append(ch)
                i += 1
    return "".join(out)

def check_file(rel, source):
    cleaned = strip_comments_keep_strings(source)
    if not any(sym in cleaned for sym in MACOS14_SYMBOLS):
        return []

    violations = []
    i, n = 0, len(cleaned)
    lineno = 1
    brace_depth = 0
    paren_depth = 0
    avail_block_depths = []      # brace depths of active `if #available(macOS 14+)` / `@available` blocks
    guard_avail_depths = []      # brace depths where a prior `guard #available(macOS 14+)` succeeded
    pending_if_avail = False     # waiting for `{` at paren_depth == 0
    pending_attr_avail = False   # `@available(macOS 14+)` on a declaration (may have `{` or single-line `= expr`)
    attr_saw_equals = False
    in_guard_cond = False
    pending_guard_avail_depth = None
    in_guard_else_depth = None
    last_kw = ""
    # Stack for string interpolation: (was_multiline, start_line, buf, saved_paren_depth)
    string_stack = []

    def is_guarded():
        # Protected if an outer/current availability block, guard-cleared scope,
        # or single-line `@available(macOS 14+)` declaration is active.
        # Only a guard's own `else` branch isn't protected by THAT guard (which
        # hasn't been pushed onto `guard_avail_depths` yet); any outer active
        # `avail_block_depths` or `guard_avail_depths` still applies.
        return bool(avail_block_depths or guard_avail_depths or pending_attr_avail)

    def check_literal(literal, start_line):
        if literal in MACOS14_SYMBOLS and not is_guarded():
            violations.append(
                f'{rel}:{start_line}: unguarded macOS 14+ SF Symbol "{literal}" (wrap in #available(macOS 14, *))'
            )

    def scan_string_until_end_or_interp(is_multiline, start_line, buf):
        nonlocal i, lineno
        while i < n:
            if is_multiline and cleaned.startswith('"""', i):
                i += 3
                check_literal("".join(buf).strip(), start_line)
                return False
            if not is_multiline and cleaned[i] == '"':
                i += 1
                check_literal("".join(buf), start_line)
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
            if pending_attr_avail and attr_saw_equals and paren_depth == 0:
                pending_attr_avail = False
                attr_saw_equals = False
            i += 1
            continue

        # Multiline string literal
        if cleaned.startswith('"""', i):
            start_line = lineno
            i += 3
            if scan_string_until_end_or_interp(True, start_line, []):
                paren_depth += 1
            continue

        # Single-line string literal
        if ch == '"':
            start_line = lineno
            i += 1
            if scan_string_until_end_or_interp(False, start_line, []):
                paren_depth += 1
            continue

        if ch == "(":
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
                major_str = m.group(3) or m.group(4)
                major = int(major_str) if major_str else 0
                if major >= 14:
                    if kind == "#" and in_guard_cond:
                        pending_guard_avail_depth = brace_depth
                    elif kind == "@":
                        pending_attr_avail = True
                        attr_saw_equals = False
                    else:
                        pending_if_avail = True
                lineno += m.group(0).count("\n")
                i = m.end()
                continue

        # Identifiers / keywords
        if ch.isalpha() or ch == "_":
            j = i + 1
            while j < n and (cleaned[j].isalnum() or cleaned[j] == "_"):
                j += 1
            word = cleaned[i:j]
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

        if ch == "=" and pending_attr_avail and paren_depth == 0:
            attr_saw_equals = True
            i += 1
            continue

        if ch == "{":
            brace_depth += 1
            if paren_depth == 0:
                if in_guard_cond and last_kw == "else":
                    in_guard_cond = False
                    if pending_guard_avail_depth is not None:
                        in_guard_else_depth = brace_depth
                        pending_guard_avail_depth = None
                elif pending_if_avail:
                    avail_block_depths.append(brace_depth)
                    pending_if_avail = False
                elif pending_attr_avail:
                    avail_block_depths.append(brace_depth)
                    pending_attr_avail = False
                    attr_saw_equals = False
            i += 1
            continue

        if ch == "}":
            if avail_block_depths and avail_block_depths[-1] == brace_depth:
                avail_block_depths.pop()
            if in_guard_else_depth is not None and brace_depth == in_guard_else_depth:
                in_guard_else_depth = None
                guard_avail_depths.append(brace_depth - 1)
            brace_depth = max(0, brace_depth - 1)
            while guard_avail_depths and guard_avail_depths[-1] > brace_depth:
                guard_avail_depths.pop()
            if paren_depth == 0:
                pending_if_avail = False
                pending_attr_avail = False
                attr_saw_equals = False
                in_guard_cond = False
            i += 1
            continue

        if ch == ";":
            if paren_depth == 0:
                pending_if_avail = False
                pending_attr_avail = False
                attr_saw_equals = False
                in_guard_cond = False
                pending_guard_avail_depth = None
            i += 1
            continue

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

print(f"checked {checked} Swift files for unguarded macOS 14+ SF Symbols ({', '.join(sorted(MACOS14_SYMBOLS))}; 0 violations)")
PY
then
    pass "macOS 14+ SF Symbol guard"
else
    fail "macOS 14+ SF Symbol guard failed"
fi

if [ "$FAILED" -ne 0 ]; then
    exit 1
fi

echo "All Halo invariants passed."
