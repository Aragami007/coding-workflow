#!/usr/bin/env bash
# check-version.sh [base-ref]: plugin.json version must change when skills/, hooks/, scripts/ or .claude-plugin/ changed.
base=${1:-origin/main}
git rev-parse --verify -q "$base" >/dev/null || exit 0   # no base to compare (first push)
git diff --name-only "$base"...HEAD | grep -qE '^(skills|hooks|scripts|\.claude-plugin)/' || exit 0
old=$(git show "$base:.claude-plugin/plugin.json" 2>/dev/null | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])') || exit 0
new=$(python3 -c 'import json;print(json.load(open(".claude-plugin/plugin.json"))["version"])')
[ "$old" != "$new" ] || { echo "version still $old but plugin files changed: bump .claude-plugin/plugin.json" >&2; exit 1; }
