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
