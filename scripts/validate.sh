#!/usr/bin/env bash
# validate.sh: `claude plugin validate . --strict --json`, run by CI (needs the claude CLI and network).
# This repo is also a project, so CLAUDE.md sits at the plugin root. validate has no ignore option
# (docs/spikes.md), so accept that one warning and fail on any other warning or error.
cd "$(git rev-parse --show-toplevel)" || exit 1
command -v claude >/dev/null || { echo "validate.sh: claude CLI not found" >&2; exit 1; }
rep=$(claude plugin validate . --strict --json 2>/dev/null); rc=$?
printf '%s' "$rep" | python3 -I -c '
import json, sys
rc = int(sys.argv[1])
OK = "CLAUDE.md at the plugin root is not loaded as project context"
try: d = json.load(sys.stdin)
except ValueError: sys.exit("plugin validate gave no JSON report")
bad = []; allowed = []
def walk(o):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == "errors" and v: bad.extend(map(str, v))
            elif k == "warnings" and v:
                for w in v:
                    (allowed if isinstance(w, dict) and w.get("path") == "root" and w.get("message", "").startswith(OK) else bad).append(w if isinstance(w, str) else str(w))
            else: walk(v)
    elif isinstance(o, list):
        for i in o: walk(i)
walk(d)
if d.get("failure"): bad.append(str(d["failure"]))
if rc > 1 or (rc == 1 and not allowed and not bad): bad.append("exit status %d with no listed problem" % rc)
if bad: sys.exit("plugin validate failed: " + "; ".join(bad))
' "$rc" || { echo "plugin validate failed" >&2; exit 1; }
