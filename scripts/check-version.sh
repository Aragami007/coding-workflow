#!/usr/bin/env bash
# check-version.sh [base-ref]: plugin.json version must be higher than the base's (cwlib.ver_key order) when skills/, hooks/, scripts/ or .claude-plugin/ changed.
base=${1:-origin/main}
git rev-parse --verify -q "$base" >/dev/null || exit 0   # no base to compare (first push)
git diff --name-only "$base"...HEAD | grep -qE '^(skills|hooks|scripts|\.claude-plugin)/' || exit 0
old=$(git show "$base:.claude-plugin/plugin.json" 2>/dev/null | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])') || exit 0
[ -f .claude-plugin/plugin.json ] || exit 0
new=$(python3 -c 'import json;print(json.load(open(".claude-plugin/plugin.json"))["version"])')
python3 -c 'import sys;sys.path.insert(0,sys.argv[1]);import cwlib;sys.exit(not cwlib.ver_key(sys.argv[3])>cwlib.ver_key(sys.argv[2]))' "$(dirname "$0")" "$old" "$new" ||
  { echo "version $new is not higher than $old on $base but plugin files changed: cw pr sets it, or raise .claude-plugin/plugin.json" >&2; exit 1; }
