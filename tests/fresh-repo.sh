#!/usr/bin/env bash
# A new repo must pass ./check full with the newest uv and ruff.
set -u
P=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
cd "$T" || exit 1
git init -q -b main . && python3 "$P/scripts/setup.py" demo >/dev/null || { echo "setup failed (kept $T)"; exit 1; }
git config user.email ci@example.com; git config user.name ci
if out=$(./check full 2>&1); then rm -rf "$T"; echo "fresh-repo: pass"; else echo "$out"; echo "fresh-repo: FAIL (kept $T)"; exit 1; fi
