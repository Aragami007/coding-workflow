#!/usr/bin/env python3
"""Fail when a skill mentions an unselected upstream skill or the issue tracker."""
import re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
BAD = r"issue tracker|setup-matt-pocock|to-tickets|triage|wayfinder|codebase-design|ask-matt|improve-codebase|implement-spec|grill-me|handoff"
bad = 0
for f in (root / "skills").rglob("*.md"):
    for i, line in enumerate(f.read_text().splitlines(), 1):
        if re.search(BAD, line, re.I):
            print(f"{f.relative_to(root)}:{i}: {line.strip()[:100]}"); bad = 1
sys.exit(bad)
