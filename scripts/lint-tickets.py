#!/usr/bin/env python3
"""lint-tickets.py <dir>: every ticket has the template sections, a valid Builder and a non-empty May edit/Check."""
import re, sys
from pathlib import Path

SECTIONS = ["Data shape", "Delivers", "May edit", "Must not touch", "Check"]
bad = 0
files = sorted(f for f in Path(sys.argv[1]).glob("[0-9]*-*.md"))
for f in files:
    t = f.read_text()
    errs = []
    if not re.match(r"# \d{3}: \S", t):
        errs.append("title must be '# NNN: <title>'")
    if not re.search(r"^Blocked by: (none|#\d+(, #\d+)*)$", t, re.M):
        errs.append("bad 'Blocked by:' line")
    if not re.search(r"^Builder: (claude|codex)$", t, re.M):
        errs.append("Builder must be claude or codex")
    for s in SECTIONS:
        m = re.search(rf"^## {s}\s*$(.*?)(?=^## |\Z)", t, re.M | re.S)
        if not m:
            errs.append(f"missing '## {s}'")
        elif s in ("Delivers", "May edit", "Check") and not m.group(1).strip():
            errs.append(f"'## {s}' is empty")
    for e in errs:
        print(f"{f}: {e}"); bad = 1
sys.exit(bad)
