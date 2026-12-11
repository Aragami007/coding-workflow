#!/usr/bin/env python3
"""lint-tickets.py <dir>: every ticket has the template sections, a valid Builder and a non-empty May edit/Check."""
import re
import sys
from pathlib import Path

EFFORTS = ("low", "medium", "high", "xhigh")  # standalone copy; smoke.sh asserts it equals cwlib.EFFORTS

SECTIONS = ["Data shape", "Delivers", "May edit", "Must not touch", "Check"]
bad = 0
files = sorted(f for f in Path(sys.argv[1]).glob("[0-9]*-*.md"))
for f in files:
    t = f.read_text()
    errs = []
    if not re.match(r"# \d{3}: \S", t):
        errs.append("title must be '# NNN: <title>'")
    if not re.search(r"^Blocked by: (none|#\d+(, #\d+)*)$", t, re.MULTILINE):
        errs.append("bad 'Blocked by:' line")
    if not re.search(r"^Builder: (claude|codex)$", t, re.MULTILINE):
        errs.append("Builder must be claude or codex")
    e = re.search(r"^Effort:\s*(\S*)", t, re.MULTILINE)
    if e and e.group(1) not in EFFORTS:
        errs.append(f"Effort must be one of {'|'.join(EFFORTS)}, got '{e.group(1)}'")
    if any(l.startswith("Issue:") for l in t.splitlines()) and len(re.findall(r"^Issue: #\d+$", t, re.MULTILINE)) != 1:
        errs.append("bad 'Issue:' line (want 'Issue: #<n>')")
    spec = re.findall(r"^Spec:.*$", t, re.MULTILINE)
    if any(l.startswith("Issue:") for l in t.splitlines()) and not spec:
        pass  # a ticket from before 030 has an Issue and may have no Spec
    elif len(spec) != 1:
        errs.append("needs one 'Spec: docs/specs/<name>.md' line (a ticket with no Issue line must name its spec)")
    else:
        m = re.fullmatch(r"Spec: (docs/specs/[^/\s]+\.md)", spec[0])
        if not m:
            errs.append(f"bad 'Spec:' line '{spec[0]}' (want 'Spec: docs/specs/<name>.md')")
        elif not (Path(m[1]).is_file() or (Path(sys.argv[1]).resolve().parent.parent / m[1]).is_file()):  # from the cwd, or the repo of docs/tickets
            errs.append(f"'Spec:' names {m[1]}, which does not exist")
    for s in SECTIONS:
        m = re.search(rf"^## {s}\s*$(.*?)(?=^## |\Z)", t, re.MULTILINE | re.DOTALL)
        if not m:
            errs.append(f"missing '## {s}'")
        elif s in ("Delivers", "May edit", "Check") and not m.group(1).strip():
            errs.append(f"'## {s}' is empty")
    for e in errs:
        print(f"{f}: {e}"); bad = 1
sys.exit(bad)
