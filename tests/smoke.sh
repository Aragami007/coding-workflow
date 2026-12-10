#!/usr/bin/env bash
# Fixture-repo checks for hooks, setup and cw. Prints FAIL lines; exit 1 on any.
set -u
P=$(cd "$(dirname "$0")/.." && pwd); H="python3 $P/scripts/hook.py"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; cd "$T"; fails=0
ok()   { echo "ok   $1"; }
bad()  { echo "FAIL $1"; fails=1; }
expect() { # name expected-rc cmd...
  n=$1; want=$2; shift 2; out=$("$@" 2>&1); rc=$?
  [ "$rc" = "$want" ] && ok "$n" || { bad "$n (rc=$rc want=$want): $out"; }
}
git init -q -b main . && git config user.email t@t && git config user.name t
python3 "$P/scripts/setup.py" >/dev/null || bad setup
[ -x check ] && ok "new repo has ./check" || bad "no ./check"
before=$(find . -path ./.git -prune -o -type f -print | sort | md5sum)
out=$(python3 "$P/scripts/setup.py"); echo "$out" | grep -q "nothing" && ok "setup rerun is a no-op" || bad "setup rerun changed files: $out"
[ "$before" = "$(find . -path ./.git -prune -o -type f -print | sort | md5sum)" ] || bad "setup rerun touched files"
git add -A && git commit -qm init
# ticket + worktree
mkdir -p docs/tickets
printf '# 001: demo\nBlocked by: none\nBuilder: claude\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > docs/tickets/001-demo.md
git add -A && git commit -qm ticket
python3 "$P/scripts/lint-tickets.py" docs/tickets && ok "ticket lint" || bad "ticket lint"
git worktree add -q -b ticket/001 .worktrees/ticket-001 main
W="$T/.worktrees/ticket-001"
j() { printf '{"cwd":"%s","tool_input":{"file_path":"%s"}}' "$1" "$2"; }
expect "edit inside May edit allowed" 0 sh -c "echo '$(j "$W" "$W/src/a.py")' | $H pre-edit"
expect "edit outside May edit blocked" 2 sh -c "echo '$(j "$W" "$W/README.md")' | $H pre-edit"
expect "edit in main checkout blocked" 2 sh -c "echo '$(j "$W" "$T/src/a.py")' | $H pre-edit"
expect "ticket file edit allowed" 0 sh -c "echo '$(j "$W" "$W/docs/tickets/001-demo.md")' | $H pre-edit"
expect "lockfile read refused" 2 sh -c "echo '$(j "$T" "$T/uv.lock")' | $H read-guard"
head -c 60000 /dev/zero | tr '\0' a > big.txt
expect "big whole read refused" 2 sh -c "echo '$(j "$T" "$T/big.txt")' | $H read-guard"
expect "normal read ok" 0 sh -c "echo '$(j "$T" "$T/check")' | $H read-guard"
printf '{"cwd":"%s","tool_input":{"command":"gh pr merge 1"}}' "$W" | $H pre-bash 2>/dev/null; [ $? = 2 ] && ok "gh pr merge denied" || bad "gh pr merge"
mkdir -p "$W/.claude"; echo '{"sandbox":{"excludedCommands":["git push *"]}}' > "$W/.claude/settings.json"
o=$(printf '{"cwd":"%s","tool_input":{"command":"git push origin x"}}' "$W" | $H pre-bash); [ -z "$o" ] && ok "excluded command not wrapped" || bad "excluded command wrapped"
o=$(printf '{"cwd":"%s","tool_input":{"command":"ls"}}' "$W" | $H pre-bash); [ -n "$o" ] && ok "other commands wrapped" || bad "ls not wrapped"
rm -r "$W/.claude"
# scope backstop at stop
git -C "$W" checkout -q -- .
printf '#!/usr/bin/env bash\nexit 0\n' > "$W/check"; git -C "$W" commit -qam "stub check"   # no uv needed
S=$(git -C "$W" rev-parse HEAD)
(cd "$W" && python3 - "$P/scripts" "$S" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L
L.update(".", "001", start_commit=sys.argv[2])
PY
)
mkdir -p "$W/src"; echo "X = 1" > "$W/src/ok.py"
expect "stop ok with only May edit files" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
echo y > "$W/stray.txt"
expect "stop blocks new file outside May edit (made via Bash)" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm "$W/stray.txt"; : > "$W/.zshrc"
expect "stop ignores empty sandbox dotfile" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm "$W/.zshrc"; echo z >> "$W/README.md"
expect "stop blocks edited tracked file outside May edit" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
git -C "$W" checkout -q -- .; rm -f "$W/src/ok.py"
(cd "$W" && python3 -c "import sys; sys.path.insert(0, '$P/scripts'); import cwlib as L; L.update('.', '001', start_commit='')")
# settings template lint
python3 - "$P/templates/settings.json" <<'PY' && ok "settings template lint" || bad "settings template lint"
import json, re, sys
d = json.load(open(sys.argv[1])); e = 0
for r in d["permissions"]["deny"]:
    inner = re.sub(r"^\w+\((.*)\)$", r"\1", r)
    if re.search(r"\*\w[^*]*\*", inner.replace(":*", "")) and not inner.startswith("Read"):
        print("deny wrapped glob:", r); e = 1
for r in d["sandbox"]["excludedCommands"]:
    if r.startswith("*") or len(r.split()) < 2 or re.fullmatch(r"\w+ \*", r):
        print("excluded too broad:", r); e = 1
sys.exit(e)
PY
# trim hook: exit line always, 30-line threshold
run_wrapped() { printf '{"cwd":"%s","tool_input":{"command":%s}}' "$W" "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")" | $H pre-bash | python3 -c 'import json,sys;print(json.load(sys.stdin)["hookSpecificOutput"]["updatedInput"]["command"])' | bash; }
o=$(run_wrapped "true"); echo "$o" | grep -q '^\[exit 0\]$' && ok "wrapped pass prints [exit 0]" || bad "no exit line on pass: $o"
o=$(run_wrapped "echo boom; exit 3"); [ $? = 0 ]; echo "$o" | grep -q '^\[exit 3\]$' && echo "$o" | grep -q boom && ok "wrapped fail prints output and [exit 3]" || bad "fail output: $o"
o=$(run_wrapped "seq 1 30"); [ "$(echo "$o" | grep -c '^[0-9]')" = 30 ] && ok "30 lines printed in full" || bad "30-line output trimmed"
o=$(run_wrapped "seq 1 31"); echo "$o" | grep -q 'full log:' && ok "31 lines trimmed with log path" || bad "31-line output not trimmed"
# cw start forwards only the override flag
mkdir -p "$T/bin"; printf '#!/bin/sh\necho "ARGS: $*"\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
git -C "$T" worktree add -q -b ticket/002 .worktrees/ticket-002 main 2>/dev/null
o=$(cd "$T" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start 002 --same-vendor-review --evil 2>&1 | tail -1); [ "$o" = "ARGS: /code:build 002 --same-vendor-review" ] && ok "cw start forwards override flag only" || bad "cw start args: $o"
o=$(cd "$T" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start 002 2>&1 | tail -1); [ "$o" = "ARGS: /code:build 002" ] && ok "cw start default has no override" || bad "cw start default: $o"
# stop hook
printf '#!/usr/bin/env bash\necho "boom: type error" >&2; exit 2\n' > "$W/check"; chmod +x "$W/check"
expect "failing check blocks stop (one terse line)" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
printf '#!/usr/bin/env bash\nexit 0\n' > "$W/check"
expect "passing check allows stop silently" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm "$W/check"
expect "repo without ./check untouched" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
expect "no check outside ticket worktree" 0 sh -c "printf '#!/bin/sh\nexit 2' > check; echo '{\"cwd\":\"$T\"}' | $H stop"
expect "cw status line" 0 sh -c "echo '{\"cwd\":\"$W\"}' | python3 $P/scripts/cw status line"
expect "cw watch once" 0 sh -c "cd $T && python3 $P/scripts/cw status show"
python3 "$P/scripts/lint-references.py" && ok "reference lint" || bad "reference lint"
exit $fails
