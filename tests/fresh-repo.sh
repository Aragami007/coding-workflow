#!/usr/bin/env bash
# A new repo must pass ./check full with the newest uv and ruff.
# A probe file passes the pinned rules but breaks ruff 0.17 defaults (I001),
# so dropping `select` from the skeleton makes this test fail.
set -u
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
P=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) && [ -d "$T" ] && T=$(CDPATH= cd "$T" && pwd) || { echo "FAIL no temp dir (mktemp: TMPDIR=${TMPDIR:-unset})"; exit 1; }
cd "$T" || exit 1
git init -q -b main . && python3 "$P/scripts/setup.py" demo >/dev/null || { echo "setup failed (kept $T)"; exit 1; }
git config user.email ci@example.com; git config user.name ci
for f in .github/workflows/automerge.yml .github/workflows/gates.yml .github/workflows/check.yml .code/check-version.sh .code/check-spec-compliance.sh .code/check-blockers.sh .code/cwlib.py; do
  [ -f "$f" ] || { echo "fresh-repo: FAIL setup did not install $f (kept $T)"; exit 1; }
done
printf 'import sys\nimport os\n\nprint(os.name, sys.argv)\n' > src/demo/probe.py
if out=$(./check full 2>&1); then rm -rf "$T"; echo "fresh-repo: pass"; else echo "$out"; echo "fresh-repo: FAIL (kept $T)"; exit 1; fi
