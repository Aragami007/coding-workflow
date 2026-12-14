#!/usr/bin/env bash
# Fixture-repo checks for hooks, setup and cw. Prints FAIL lines; exit 1 on any.
set -u
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE   # pre-push sets these; the fixture must not touch the real repo
# bare fixture repos are read with --git-dir: git refuses an implicit bare repo when safe.bareRepository=explicit
[ -n "${SMOKE_CRASH:-}" ] && exit 3   # simulates a crash before any output
P=$(cd "$(dirname "$0")/.." && pwd); H="python3 $P/scripts/hook.py"
T=$(mktemp -d) && [ -d "$T" ] && cd "$T" || { echo "FAIL no temp dir (mktemp: TMPDIR=${TMPDIR:-unset}); not running in the real repo"; exit 1; }   # an empty T would run the fixture here
trap 'rm -rf "$T"' EXIT; fails=0
export CW_PLUGIN_CACHE="$T/nocache"   # cw and the shim never read the real plugin cache
mkdir "$T/nocl"; printf '#!/bin/sh\nexit 1\n' > "$T/nocl/claude"; chmod +x "$T/nocl/claude"; PATH="$T/nocl:$PATH"   # setup.py runs `claude plugin list`; never reach the real CLI from a check
printf '#!/bin/sh\nexit 0\n' > "$T/nocl/notify-send"; chmod +x "$T/nocl/notify-send"   # 036: hooks notify; a check never reaches the real desktop,
export CW_CONFIG_DIR="$T/cfg"; unset TMUX TMUX_PANE   # the user's ntfy topic or their tmux window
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
mkdir -p docs/tickets docs/specs; printf '# demo\n' > docs/specs/demo.md
printf '# 001: demo\nBlocked by: none\nBuilder: claude\nSpec: docs/specs/demo.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n- check\n## Must not touch\nx\n## Check\nx\n' > docs/tickets/001-demo.md
git add -A && git commit -qm ticket
python3 "$P/scripts/lint-tickets.py" docs/tickets && ok "ticket lint" || bad "ticket lint"
LT="$T/ltr/docs/tickets"; mkdir -p "$LT" "$T/ltr/docs/specs"; cp docs/specs/demo.md "$T/ltr/docs/specs/demo.md"   # a lint fixture is a repo: Spec: paths resolve against it
lt() { sed "s/^Builder: claude$/Builder: claude\n$2/" docs/tickets/001-demo.md > "$LT/$1-x.md"; }   # $2 = extra header line
rm -f "$LT"/*; lt 011 "Effort: hgih"
o=$(python3 "$P/scripts/lint-tickets.py" "$LT" 2>&1); [ $? -ne 0 ] && echo "$o" | grep -q "011-x.md" && echo "$o" | grep -q hgih && ok "lint rejects Effort: hgih naming file and value" || bad "lint bad Effort: $o"
rm -f "$LT"/*; lt 012 "Effort: xhigh"; cp docs/tickets/001-demo.md "$LT/013-y.md"; sed -i 's/^# 001/# 013/' "$LT/013-y.md"
python3 "$P/scripts/lint-tickets.py" "$LT" && ok "lint accepts xhigh and no Effort line" || bad "lint rejected valid Effort"
# 030: Spec: is required on a ticket with no Issue: line, and must name an existing file
rm -f "$LT"/*; grep -v '^Spec:' docs/tickets/001-demo.md > "$LT/014-nospec.md"; sed -i 's/^# 001/# 014/' "$LT/014-nospec.md"
o=$(python3 "$P/scripts/lint-tickets.py" "$LT" 2>&1); [ $? -ne 0 ] && echo "$o" | grep -q '014-nospec.md' && echo "$o" | grep -q 'Spec:' && ok "lint requires Spec: on a ticket with no Issue line" || bad "lint missing Spec: $o"
sed 's/^Builder: claude$/Builder: claude\nIssue: #14/' "$LT/014-nospec.md" > "$LT/015-issue.md"; sed -i 's/^# 014/# 015/' "$LT/015-issue.md"; rm "$LT/014-nospec.md"
python3 "$P/scripts/lint-tickets.py" "$LT" && ok "lint passes a ticket with an Issue line and no Spec:" || bad "lint rejected an old ticket without Spec:"
sed 's/^Issue: #14$/Spec: docs\/specs\/nope.md/' "$LT/015-issue.md" > "$LT/016-gone.md"; sed -i 's/^# 015/# 016/' "$LT/016-gone.md"; rm "$LT/015-issue.md"
o=$(python3 "$P/scripts/lint-tickets.py" "$LT" 2>&1); [ $? -ne 0 ] && echo "$o" | grep -q '016-gone.md' && echo "$o" | grep -q 'nope.md' && ok "lint rejects a Spec: that names no file" || bad "lint missing spec file: $o"
rm -f "$LT"/*; cp docs/tickets/001-demo.md "$LT/017-cwd.md"; sed -i 's/^# 001/# 017/' "$LT/017-cwd.md"; mv "$T/ltr/docs/specs/demo.md" "$T/ltr/docs/specs/other.md"   # demo.md exists in the cwd, not in the repo that owns the ticket
o=$(python3 "$P/scripts/lint-tickets.py" "$LT" 2>&1); [ $? -ne 0 ] && echo "$o" | grep -q 'demo.md' && ok "lint resolves Spec: in the repo that owns the ticket, not the cwd" || bad "lint cwd spec: $o"
rm -f "$LT"/*
python3 "$P/scripts/lint-tickets.py" "$P/docs/tickets" && ok "every ticket in this repo passes the lint" || bad "repo tickets fail the lint"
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
mkdir -p "$W/src"; echo "X = 1" > "$W/src/ok.py"
expect "stop ok with only May edit files" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
echo y > "$W/stray.txt"
expect "stop blocks new file outside May edit (made via Bash)" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm "$W/stray.txt"; : > "$W/.zshrc"
expect "stop ignores empty sandbox dotfile" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm "$W/.zshrc"
mkdir -p "$W/.claude/hooks"; : > "$W/.claude/agents"; : > "$W/.claude/launch.json"; : > "$W/.claude/hooks/x"; : > "$W/.mcp.json"
expect "stop ignores empty sandbox placeholders under dot folders (.claude/agents, launch.json)" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
echo real > "$W/.claude/loop.md"
expect "stop still blocks a non-empty file under .claude" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm -rf "$W/.claude" "$W/.mcp.json"; mkdir -p "$W/lib"; : > "$W/lib/empty.py"
expect "stop still blocks an empty file outside dot folders" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
rm -rf "$W/lib"; echo z >> "$W/README.md"
expect "stop blocks edited tracked file outside May edit" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
git -C "$W" checkout -q -- .; rm -f "$W/src/ok.py" "$W/README.md"
# review base: derived, stable across restarts
st() { python3 -c "import json,subprocess;d=subprocess.check_output(['git','-C','$T','rev-parse','--path-format=absolute','--git-common-dir'],text=True).strip();print(json.load(open(d+'/coding-workflow/state/$1.json')).get('$2',''))"; }
base0=$(git -C "$W" merge-base main HEAD)
echo "{\"cwd\":\"$W\"}" | $H session-start
echo "X = 2" > "$W/src/new.py"; git -C "$W" add -A; git -C "$W" commit -qm work
echo "{\"cwd\":\"$W\"}" | $H session-start
[ "$(cd "$T" && python3 "$P/scripts/cw" status base 001)" = "$base0" ] && ok "cw status base prints the derived base" || bad "cw status base"
git -C "$T" branch -m main mainx   # base branch missing: merge-base fails
expect "stop fails closed when the review base is missing" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
o=$(echo "{\"cwd\":\"$W\"}" | $H stop 2>&1); echo "$o" | grep -q "Scope guard: no review base for ticket 001 (git merge-base main HEAD failed)." && ok "stop names the missing review base" || bad "no-base message: $o"
o=$(cd "$T" && python3 "$P/scripts/cw" status base 001 2>&1); rc=$?; [ $rc -ne 0 ] && echo "$o" | grep -q "no review base for ticket 001" && ok "cw status base fails on a missing base" || bad "cw status base rc=$rc out=$o"
git -C "$T" branch -m mainx main
echo y > "$W/stray.txt"; git -C "$W" add -A; git -C "$W" commit -qm stray
echo "{\"cwd\":\"$W\"}" | $H session-start   # as after /clear
expect "stop still blocks a committed stray file after restart" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
git -C "$W" revert --no-edit HEAD >/dev/null
printf '# 006: stacked\nBlocked by: #001\nBuilder: claude\nSpec: docs/specs/demo.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > "$T/docs/tickets/006-stacked.md"
git -C "$T" worktree add -q -b ticket/006 .worktrees/ticket-006 ticket/001; git -C "$T/.worktrees/ticket-006" commit -q --allow-empty -m s6
[ "$(cd "$T" && python3 "$P/scripts/cw" status base 006)" = "$(git -C "$T" rev-parse ticket/001)" ] && ok "stacked ticket's base is the blocker branch" || bad "stacked base: $(cd "$T" && python3 "$P/scripts/cw" status base 006)"
# the ticket merged origin/main while local main is stale (023): merged-in files are not the ticket's
git -C "$T" worktree add -q -b upstream "$T/up" main; echo u > "$T/up/OTHER.md"; git -C "$T/up" add -A; git -C "$T/up" commit -qm up
git -C "$T" update-ref refs/remotes/origin/main upstream; git -C "$W" merge -q --no-edit upstream
expect "stop ignores files merged in from origin/main while local main is stale" 0 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
echo y > "$W/stray2.txt"; git -C "$W" add -A; git -C "$W" commit -qm stray2
expect "stop still blocks the ticket's own stray file after that merge" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
git -C "$W" reset -q --hard HEAD~2; git -C "$T" update-ref -d refs/remotes/origin/main; git -C "$T" worktree remove --force "$T/up"; git -C "$T" branch -qD upstream
# pre-bash deny anywhere a command starts; per-call log
pb() { printf '{"cwd":"%s","tool_use_id":"%s","tool_input":{"command":%s}}' "$W" "$2" "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")" | $H pre-bash; }
expect "pre-bash denies cd x && gh pr merge" 2 pb 'cd x && gh pr merge 1' id1
expect "pre-bash denies echo a; git push origin main" 2 pb 'echo a; git push origin main' id1
expect "pre-bash allows git push origin ticket/001" 0 pb 'git push origin ticket/001' id1
expect "pre-bash allows echo gh pr merge" 0 pb 'echo gh pr merge' id1
l1=$(pb ls idA | grep -o '[^ "]*\.log' | head -1); l2=$(pb ls idB | grep -o '[^ "]*\.log' | head -1)
[ -n "$l1" ] && [ "$l1" != "$l2" ] && echo "$l1" | grep -q idA && ok "log path differs per tool_use_id" || bad "log paths: $l1 $l2"
l3=$(pb ls "" | grep -o '[^ "]*\.log' | head -1); l4=$(pb ls "" | grep -o '[^ "]*\.log' | head -1)
[ -n "$l3" ] && [ "$l3" != "$l4" ] && ok "log path random when tool_use_id absent" || bad "fallback log paths: $l3 $l4"
# CI runs the checks and the validate job; pre-push is fast and makes no claude call
grep -q 'run: ./check full' "$P/.github/workflows/check.yml" && ok "CI runs ./check full" || bad "check.yml does not run ./check full"
grep -q 'bash scripts/validate.sh' "$P/.github/workflows/check.yml" && grep -q 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC' "$P/.github/workflows/check.yml" && ok "CI has a validate job" || bad "check.yml has no validate job"
expect "./check full fails when smoke.sh crashes" 2 sh -c "cd $P && SMOKE_CRASH=1 ./check full"
mkdir -p "$T/vr/.githooks" "$T/vr/tests" "$T/vr/scripts" "$T/vb"; cp "$P/.githooks/pre-push" "$T/vr/.githooks/"
printf 'touch "$(dirname "$0")/ran"\nexit 1\n' > "$T/vr/tests/smoke.sh"; printf 'exit 0\n' > "$T/vr/scripts/check-version.sh"
printf '#!/bin/sh\ntouch "%s/called"\nexit 1\n' "$T/vb" > "$T/vb/claude"; chmod +x "$T/vb/claude"
git init -q "$T/vr"
pp() { sh -c "cd $T/vr && PATH=$T/vb:\$PATH bash .githooks/pre-push"; }
expect "pre-push passes when smoke.sh and claude would fail" 0 pp
[ ! -e "$T/vr/tests/ran" ] && [ ! -e "$T/vb/called" ] && ok "pre-push runs no smoke and no claude" || bad "pre-push ran smoke or claude"
printf 'exit 1\n' > "$T/vr/scripts/check-version.sh"
expect "pre-push fails when check-version fails" 1 pp
# 031: blocker CI check, with gh returning merged PRs only for ticket/002
mkdir -p "$T/bc/bin" "$T/bc/docs/tickets"
cat > "$T/bc/bin/gh" <<'SH'
#!/bin/sh
case "$*" in
  'pr list --head ticket/001 --base main --state merged --json number') echo '[]' ;;
  'pr list --head ticket/002 --base main --state merged --json number') echo '[{"number":42}]' ;;
  *) echo "unexpected gh args: $*" >&2; exit 2 ;;
esac
SH
chmod +x "$T/bc/bin/gh"
bc() { (cd "$T/bc" && PATH="$T/bc/bin:$PATH" bash "$P/scripts/check-blockers.sh" "$1"); }
for blockers in '#001' '#002' none '#002, #001'; do
  printf 'Blocked by: %s\n' "$blockers" > "$T/bc/docs/tickets/031-blockers.md"
  case "$blockers" in
    '#002') expect "blockers passes with a merged blocker" 0 bc ticket/031 ;;
    none) expect "blockers passes with no blockers" 0 bc ticket/031 ;;
    *)
      o=$(bc ticket/031 2>&1); rc=$?
      [ "$rc" = 1 ] && [ "$o" = 'blocker #001 not merged into main' ] && ok "blockers fails for $blockers" || bad "blockers for $blockers (rc=$rc): $o"
      ;;
  esac
done
expect "blockers passes for a non-ticket head" 0 bc feature/031
# 029: check-version.sh needs a version higher than the base's, in cwlib.ver_key order
cvt() { # name want-rc old new [changed path, default scripts/a.sh]
  rm -rf "$T/cv"; mkdir -p "$T/cv/.claude-plugin" "$T/cv/scripts" "$T/cv/docs"; git init -q -b main "$T/cv"
  printf '{"version": "%s"}\n' "$3" > "$T/cv/.claude-plugin/plugin.json"; echo a > "$T/cv/scripts/a.sh"; echo a > "$T/cv/docs/d.md"
  git -C "$T/cv" add -A; git -C "$T/cv" -c user.email=t@t -c user.name=t commit -qm base; git -C "$T/cv" checkout -qb b
  printf '{"version": "%s"}\n' "$4" > "$T/cv/.claude-plugin/plugin.json"; echo b >> "$T/cv/${5:-scripts/a.sh}"
  git -C "$T/cv" add -A; git -C "$T/cv" -c user.email=t@t -c user.name=t commit -qm work
  expect "$1" "$2" sh -c "cd $T/cv && bash $P/scripts/check-version.sh main"
}
cvt "check-version fails on an equal version" 1 0.2.12 0.2.12
cvt "check-version fails on a lower version" 1 0.2.12 0.2.11
cvt "check-version passes on a higher version" 0 0.2.12 0.2.13
cvt "check-version passes 0.10.0 over 0.9.0" 0 0.9.0 0.10.0
cvt "check-version fails 0.9.0 over 0.10.0" 1 0.10.0 0.9.0
cvt "check-version passes 0.2.0 over 0.2.0-rc10" 0 0.2.0-rc10 0.2.0
cvt "check-version passes a docs-only diff with no bump" 0 0.2.12 0.2.12 docs/d.md
o=$(cd "$T/cv" && git checkout -q main && git checkout -qb c && echo c >> scripts/a.sh && git -c user.email=t@t -c user.name=t commit -qam c 2>&1; bash "$P/scripts/check-version.sh" main 2>&1); [ $? = 1 ] && echo "$o" | grep -q '0.2.12' && ok "check-version error names the version" || bad "check-version message: $o"
rm -rf "$T/cv"; mkdir -p "$T/cv/scripts"; git init -q -b main "$T/cv"; echo a > "$T/cv/scripts/a.sh"; git -C "$T/cv" add -A; git -C "$T/cv" -c user.email=t@t -c user.name=t commit -qm base
git -C "$T/cv" checkout -qb b; echo b >> "$T/cv/scripts/a.sh"; git -C "$T/cv" -c user.email=t@t -c user.name=t commit -qam work
expect "check-version passes with no plugin.json" 0 sh -c "cd $T/cv && bash $P/scripts/check-version.sh main"
# 030: check-spec-compliance.sh <head> <base> <body>: the PR body line must carry the fingerprint of the ticket's own diff
sg() { git -C "$T/sc" -c user.email=t@t -c user.name=t "$@"; }
scfix() { # main holds plugin.json 0.2.12 and two 30-line files; ticket/050 changes line 10 of a.txt
  rm -rf "$T/sc"; mkdir -p "$T/sc/.claude-plugin" "$T/sc/src"; git init -q -b main "$T/sc"
  printf '{\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$T/sc/.claude-plugin/plugin.json"; seq 1 30 > "$T/sc/src/a.txt"; seq 1 30 > "$T/sc/src/b.txt"
  sg add -A; sg commit -qm base; sg checkout -qb ticket/050; sed -i '10s/.*/ten/' "$T/sc/src/a.txt"; sg commit -qam work
}
fpl() { (cd "${FPDIR:-$T/sc}" && python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;print(L.fingerprint('.', *sys.argv[1:]))" "$@"); }   # cwlib.fingerprint(base [, tip]) in a repo
scfp() { fpl "$(cd "$T/sc" && git merge-base main HEAD)"; }
scx() { (cd "$T/sc" && printf '%s\n' "$2" | bash "$P/scripts/check-spec-compliance.sh" "${3:-ticket/050}" "${4:-main}" - 2>&1); }   # name-less: body head base
scfix; FP=$(scfp); [ -n "$FP" ] && ok "fingerprint fixture has a diff" || bad "no fingerprint"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 0 ] && ok "spec-compliance passes on a matching line" || bad "spec-compliance match: $o"
o=$(scx x "Summary only"); [ $? = 1 ] && echo "$o" | grep -qi 'no .Spec compliance' && ok "spec-compliance fails on a missing line" || bad "spec-compliance missing: $o"
o=$(scx x "Spec compliance: pass 0123456789abcdef0123456789abcdef01234567"); [ $? = 1 ] && echo "$o" | grep -qi 'stale' && ok "spec-compliance fails on a wrong fingerprint" || bad "spec-compliance wrong: $o"
o=$(scx x "Spec compliance: fail: the ticket asks for tests"); [ $? = 1 ] && ok "spec-compliance fails on a fail line" || bad "spec-compliance fail line: $o"
o=$(scx x "Spec compliance: pass $FP
Spec compliance: fail: edited on GitHub"); [ $? = 1 ] && echo "$o" | grep -q 'more than one' && ok "spec-compliance fails on a body with two verdict lines" || bad "spec-compliance two lines: $o"
o=$(cd "$T/sc" && printf 'Summary\r\nSpec compliance: pass %s\r\n' "$FP" | bash "$P/scripts/check-spec-compliance.sh" ticket/050 main - 2>&1); [ $? = 0 ] && ok "spec-compliance accepts a CRLF body" || bad "spec-compliance crlf: $o"
printf 'Summary\nSpec compliance: pass %s\n' "$FP" > "$T/sc.body"; o=$(cd "$T/sc" && bash "$P/scripts/check-spec-compliance.sh" ticket/050 main "$T/sc.body" 2>&1); [ $? = 0 ] && ok "spec-compliance reads the body from a file" || bad "spec-compliance file: $o"
o=$(scx x "" feature/x); [ $? = 0 ] && ok "spec-compliance passes a non-ticket head" || bad "spec-compliance non-ticket: $o"
# main moves near the ticket's change (a.txt line 14, a version bump) and is merged in; then the version is set again: still the same fingerprint
sg checkout -q main; sed -i '14s/.*/fourteen/' "$T/sc/src/a.txt"; sed -i 's/0.2.12/0.2.13/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "main moves"
sg checkout -q ticket/050; sg merge -q --no-edit main; sed -i 's/0.2.13/0.2.14/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "Version 0.2.14"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 0 ] && ok "spec-compliance still passes after a merge of main next to the change and a version change" || bad "spec-compliance after merge: $o"
sed -i '20s/.*/changed/' "$T/sc/src/b.txt"; sg commit -qam "code change after the verdict"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance fails on a code change after the verdict" || bad "spec-compliance code change: $o"
# a stacked ticket: its base is the blocker's branch; after the blocker merges and the ticket is rebased onto main the fingerprint is the same
scfix; sg checkout -q main; sg checkout -qb ticket/049; sed -i '5s/.*/five/' "$T/sc/src/b.txt"; sg commit -qam blocker
sg checkout -q -b ticket/051; sed -i '20s/.*/twenty/' "$T/sc/src/a.txt"; sg commit -qam stacked
FP=$(fpl ticket/049)
o=$(scx x "Spec compliance: pass $FP" ticket/051 ticket/049); [ $? = 0 ] && ok "spec-compliance passes a stacked PR against its blocker's branch" || bad "spec-compliance stacked: $o"
sg checkout -q main; sed -i '1s/.*/one/' "$T/sc/src/b.txt"; sg commit -qam "main moves"; sg merge -q --no-ff --no-edit ticket/049
sg checkout -q ticket/051; sg rebase -q --onto main ticket/049 ticket/051
o=$(scx x "Spec compliance: pass $FP" ticket/051 main); [ $? = 0 ] && ok "spec-compliance: same fingerprint after a restack onto main" || bad "spec-compliance restack: $o"
# the ticket edits the manifest line next to the version; the version bump joins that hunk and still leaves the fingerprint alone
scfix; sed -i 's/"name": "x"/"name": "y"/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "rename"; FP=$(scfp)
sed -i 's/0.2.12/0.2.13/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "Version 0.2.13"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 0 ] && ok "spec-compliance: a version bump in the hunk of a manifest edit keeps the fingerprint" || bad "spec-compliance manifest hunk: $o"
# only the release version is masked: a version inside the manifest (a dependency) is part of the fingerprint
scfix; sg checkout -q main; printf '{\n  "name": "x",\n  "version": "0.2.12",\n  "dependencies": [{"name": "d", "version": "1"}]\n}\n' > "$T/sc/.claude-plugin/plugin.json"; sg commit -qam deps
sg checkout -q ticket/050; sg merge -q --no-edit main; FP=$(scfp); sed -i 's/"version": "1"/"version": "2"/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "dependency 2"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: a change to a nested version is a change" || bad "spec-compliance nested version: $o"
# whitespace and where a hunk sits are part of the fingerprint (git patch-id ignores both)
scfix; printf 'label = "New York"\n' >> "$T/sc/src/a.txt"; sg commit -qam label; FP=$(scfp); sed -i 's/New York/NewYork/' "$T/sc/src/a.txt"; sg commit -qam "no space"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: a space inside a string literal is part of the fingerprint" || bad "spec-compliance literal space: $o"
scfix; printf 'if x:\n    y = 1\n' >> "$T/sc/src/a.txt"; sg commit -qam block; FP=$(scfp); sed -i 's/^    y = 1/y = 1/' "$T/sc/src/a.txt"; sg commit -qam dedent
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: indentation is part of the fingerprint" || bad "spec-compliance indentation: $o"
scfix; sed -i '5a dup' "$T/sc/src/b.txt"; sg commit -qam "dup after 5"; FP=$(scfp); sg checkout -q main -- src/b.txt; sed -i '15a dup' "$T/sc/src/b.txt"; sg commit -qam "dup after 15"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: the same line added at another place is a change" || bad "spec-compliance moved hunk: $o"
# the top-level version is masked whatever the key order; a nested version is not
scfix; sg checkout -q main; printf '{\n  "dependencies": [{"name": "d", "version": "1"}],\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "manifest"
sg checkout -q ticket/050; sg merge -q --no-edit main; FP=$(scfp); sed -i 's/"version": "0.2.12"/"version": "0.2.13"/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "Version 0.2.13"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 0 ] && ok "spec-compliance: the top-level version after a nested one is masked" || bad "spec-compliance version order: $o"
sed -i 's/"version": "1"/"version": "2"/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "dependency 2"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: a nested version before the top-level one is a change" || bad "spec-compliance nested first: $o"
# the fingerprint is of the commit that was reviewed, whatever HEAD is now
scfix; X=$(git -C "$T/sc" rev-parse HEAD); B=$(git -C "$T/sc" merge-base main HEAD); FP=$(fpl "$B"); sed -i '20s/.*/later/' "$T/sc/src/b.txt"; sg commit -qam later
[ -n "$FP" ] && [ "$(fpl "$B" "$X")" = "$FP" ] && [ "$(fpl "$B" HEAD)" != "$FP" ] && ok "fingerprint of a given commit ignores the current HEAD" || bad "fingerprint of tip: want=$FP got=$(fpl "$B" "$X") head=$(fpl "$B" HEAD)"
# an edit moved to another block with similar neighbours is told apart by its wider context
scfix; sg checkout -q main; printf 'x\nx\nx\nx\nx\nx\nx\nx\nx\nx\nx\nx\n' > "$T/sc/src/c.txt"; sg add src/c.txt; sg commit -qm c; sg checkout -q ticket/050; sg merge -q --no-edit main
sed -i '3s/.*/y/' "$T/sc/src/c.txt"; sg commit -qam "edit 3"; FP=$(scfp)
sed -i '3s/.*/x/;9s/.*/y/' "$T/sc/src/c.txt"; sg commit -qam "edit 9"; FP2=$(scfp)
[ -n "$FP" ] && [ "$FP" != "$FP2" ] && ok "fingerprint: the same edit in another block of repeated lines differs" || bad "block move: $FP $FP2"
# git settings do not change the fingerprint: this manifest edit has other hunks under diff.algorithm=patience
scfix; sg checkout -q main; printf '}\nz\nz\n}\nx\nz\ny\nw\n' > "$T/sc/.claude-plugin/plugin.json"; sg commit -qam m1
sg checkout -q ticket/050; sg merge -q --no-edit main; B=$(git -C "$T/sc" merge-base main HEAD); printf 'w\nz\ny\nz\n}\n}\nx\nz\n' > "$T/sc/.claude-plugin/plugin.json"; sg commit -qam m2
F1=$(fpl "$B"); F2=$(cd "$T/sc" && GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.algorithm GIT_CONFIG_VALUE_0=patience python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;print(L.fingerprint('.', sys.argv[1]))" "$B")
[ -n "$F1" ] && [ "$F1" = "$F2" ] && ok "fingerprint: a manifest edit hashes the same under another diff.algorithm" || bad "diff config: $F1 $F2"
# a user's diff layout settings (blank-line suppression, prefixes, relative paths) do not change the fingerprint: the tree diff and the manifest diff pin them
scfix; sg checkout -q main; printf '{\n  "name": "x",\n\n  "keywords": ["a"],\n  "version": "0.2.12",\n\n  "author": "t"\n}\n' > "$T/sc/.claude-plugin/plugin.json"; printf 'one\n\nthree\nfour\n\nsix\n' > "$T/sc/src/d.txt"; sg add -A; sg commit -qm "base with blank lines"
sg checkout -q ticket/050; sg merge -q --no-edit main; B=$(git -C "$T/sc" merge-base main HEAD)
sed -i 's/\["a"\]/["a", "b"]/' "$T/sc/.claude-plugin/plugin.json"; printf 'one\n\nthree\nFOUR\n\nsix\n' > "$T/sc/src/d.txt"; sg commit -qam "edit next to blank lines"
printf '[diff]\n\tsuppressBlankEmpty = true\n\tnoprefix = true\n\tmnemonicPrefix = true\n\trelative = true\n' > "$T/difflayout.cfg"
F1=$(fpl "$B"); F2=$(GIT_CONFIG_GLOBAL="$T/difflayout.cfg" fpl "$B"); F3=$(GIT_CONFIG_GLOBAL="$T/difflayout.cfg" FPDIR="$T/sc/src" fpl "$B")
[ -n "$F1" ] && [ "$F1" = "$F2" ] && [ "$F1" = "$F3" ] && ok "fingerprint: diff layout settings in the user's git config (also from a subfolder) do not change it" || bad "diff layout config: $F1 $F2 $F3"
# the git calls of the fingerprint run in an isolated config: a low core.bigFileThreshold (files read as binary), GIT_DIFF_OPTS, and a global or system config do not change it
printf '[core]\n\tbigFileThreshold = 10\n' > "$T/bigfile.cfg"
F4=$(GIT_CONFIG_GLOBAL="$T/bigfile.cfg" fpl "$B"); F5=$(GIT_DIFF_OPTS=--unified=0 fpl "$B"); F6=$(GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.bigFileThreshold GIT_CONFIG_VALUE_0=10 fpl "$B"); F7=$(GIT_EXTERNAL_DIFF=/bin/false fpl "$B")
[ -n "$F1" ] && [ "$F1" = "$F4" ] && [ "$F1" = "$F5" ] && [ "$F1" = "$F6" ] && [ "$F1" = "$F7" ] && ok "fingerprint: a low core.bigFileThreshold, GIT_DIFF_OPTS and GIT_EXTERNAL_DIFF do not change it" || bad "isolated git config: $F1 big=$F4 opts=$F5 env-config=$F6 ext=$F7"
# a mode change of plugin.json is part of the fingerprint
scfix; FP=$(scfp); chmod +x "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "mode"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: a mode change of plugin.json is a change" || bad "manifest mode: $o"
# only the root manifest is exempt: a manifest of the same name in another folder is code
scfix; FP=$(scfp); mkdir -p "$T/sc/fixtures/.claude-plugin"; printf '{"version": "1"}\n' > "$T/sc/fixtures/.claude-plugin/plugin.json"; sg add -A; sg commit -qm "a fixture manifest"
o=$(scx x "Spec compliance: pass $FP"); [ $? = 1 ] && ok "spec-compliance: a plugin.json in another folder is part of the fingerprint" || bad "spec-compliance other manifest: $o"
# 040: check-spec-compliance.sh hashes the head ref it is given, not the checked-out HEAD; with no local ref of that name it uses origin/<head>
scfix; FP=$(scfp); sg checkout -q main
o=$(scx x "Spec compliance: pass $FP"); [ $? = 0 ] && ok "spec-compliance hashes the head it is given, not HEAD" || bad "spec-compliance given head: $o"
sg update-ref refs/remotes/origin/ticket/050 ticket/050; sg branch -q -D ticket/050
o=$(scx x "Spec compliance: pass $FP"); [ $? = 0 ] && ok "spec-compliance falls back to origin/<head> when there is no local ref" || bad "spec-compliance origin head: $o"
o=$(scx x "Spec compliance: pass $FP" ticket/999); [ $? = 1 ] && echo "$o" | grep -q 'ticket/999' && ok "spec-compliance names a head that does not exist" || bad "spec-compliance missing head: $o"
# 040: the fingerprint splits patch records on LF only: an edit after a bare CR is never mistaken for a header
scfix; printf 'a\r@@ one\n' >> "$T/sc/src/a.txt"; sg commit -qam cr1; F1=$(scfp); sed -i 's/@@ one/@@ two/' "$T/sc/src/a.txt"; sg commit -qam cr2; F2=$(scfp)
[ -n "$F1" ] && [ "$F1" != "$F2" ] && ok "fingerprint: an edit after a bare CR is a change" || bad "bare CR: $F1 $F2"
# 040: a mode-only change of plugin.json keeps its fingerprint across a version bump
scfix; chmod +x "$T/sc/.claude-plugin/plugin.json"; sg commit -qam mode; F1=$(scfp); sed -i 's/0.2.12/0.2.13/' "$T/sc/.claude-plugin/plugin.json"; sg commit -qam "Version 0.2.13"; F2=$(scfp)
[ -n "$F1" ] && [ "$F1" = "$F2" ] && ok "fingerprint: a mode-only manifest change keeps it across a version bump" || bad "mode and version: $F1 $F2"
# 040: path quoting is pinned: a local core.quotePath=false does not change the fingerprint
scfix; printf 'x\n' > "$T/sc/src/$(printf '\303\251').txt"; sg add -A; sg commit -qm nonascii; F1=$(scfp); sg config core.quotePath false; F2=$(scfp)
[ -n "$F1" ] && [ "$F1" = "$F2" ] && ok "fingerprint: core.quotePath=false does not change it" || bad "quotePath: $F1 $F2"
rm -rf "$T/sc" "$T/sc.body"
# scripts/validate.sh (013 filter, run by CI): accepts the CLAUDE.md-at-root warning only (fixture repo, stub claude)
cv() { printf '#!/bin/sh\ncat <<'"'"'J'"'"'\n%s\nJ\nexit %s\n' "$1" "$2" > "$T/vb/claude"; chmod +x "$T/vb/claude"; }
pv() { sh -c "cd $T/vr && PATH=$T/vb:\$PATH bash $P/scripts/validate.sh"; }
W1='{"path":"root","message":"CLAUDE.md at the plugin root is not loaded as project context. x","code":null}'
printf '#!/bin/sh\necho "error: broken manifest"\nexit 1\n' > "$T/vb/claude"; chmod +x "$T/vb/claude"
expect "validate.sh fails when validate reports an error" 1 pv
cv '{"contents":{"errors":[],"warnings":['"$W1"']},"failure":null}' 1
expect "validate.sh accepts only the CLAUDE.md root warning" 0 pv
cv '{"contents":{"errors":[],"warnings":['"$W1"',{"path":"x","message":"other"}]},"failure":null}' 1
expect "validate.sh fails on any other warning" 1 pv
cv '{"contents":{"errors":["bad"],"warnings":[]},"failure":null}' 1
expect "validate.sh fails on a JSON error entry" 1 pv
cv '{"contents":{"errors":[],"warnings":[]},"failure":null}' 1
expect "validate.sh fails on exit 1 with no listed problem" 1 pv
cv '{"contents":{"errors":[],"warnings":['"$W1"']},"failure":null}' 2
expect "validate.sh fails on an unexpected exit status" 1 pv
cv '{"contents":{"errors":[],"warnings":[]},"failure":null}' 0
expect "validate.sh passes a clean report" 0 pv
# cw-shim picks the newest installed plugin version (release above rc, rc10 above rc9) and passes arguments through
mkver() { mkdir -p "$1/$2/scripts"; printf 'import os, sys\nprint(os.path.basename(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), *sys.argv[1:])\n' > "$1/$2/scripts/cw"; chmod +x "$1/$2/scripts/cw"; }
shim() { CW_PLUGIN_CACHE=$1 python3 "$P/scripts/cw-shim" "${@:2}" 2>&1; }
mkver "$T/c1" 0.2.0-rc5; mkver "$T/c1" 0.2.0; mkdir -p "$T/c1/builtin"
[ "$(shim "$T/c1" status set 014)" = "0.2.0 status set 014" ] && ok "shim picks 0.2.0 over 0.2.0-rc5 and passes arguments" || bad "shim c1: $(shim "$T/c1" status set 014)"
mkver "$T/c2" 0.2.0-rc9; mkver "$T/c2" 0.2.0-rc10
[ "$(shim "$T/c2" next)" = "0.2.0-rc10 next" ] && ok "shim picks 0.2.0-rc10 over 0.2.0-rc9" || bad "shim c2: $(shim "$T/c2" next)"
mkver "$T/c3" 0.9.0; mkver "$T/c3" 0.10.0
[ "$(shim "$T/c3" next)" = "0.10.0 next" ] && ok "shim picks 0.10.0 over 0.9.0" || bad "shim c3: $(shim "$T/c3" next)"
mkver "$T/c4" 0.2.0; mkver "$T/c4" 0.2.1+build
[ "$(shim "$T/c4" next)" = "0.2.1+build next" ] && ok "shim ignores build metadata when ordering" || bad "shim c4: $(shim "$T/c4" next)"
expect "shim fails when no version is installed" 1 sh -c "CW_PLUGIN_CACHE=$T/none python3 $P/scripts/cw-shim next"
# settings template lint: rtk twins on every exclusion and Bash deny rule, no broad exclusions
lint_settings() { python3 - "$1" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1])); e = 0
ex = d["sandbox"]["excludedCommands"]; deny = d["permissions"]["deny"]
OK_INNER = re.compile(r"^(rtk )?(python3 \"?\*/scripts/cw\"? |node \*/plugins/cache/openai-codex/codex/\*/scripts/codex-companion\.mjs)")
for r in deny:
    inner = re.sub(r"^\w+\((.*)\)$", r"\1", r)
    if re.search(r"\*\w[^*]*\*", inner.replace(":*", "")) and not inner.startswith("Read"):
        print("deny wrapped glob:", r); e = 1
    if r.startswith("Bash(") and not r.startswith("Bash(rtk ") and "Bash(rtk " + r[5:] not in deny:
        print("deny rule has no rtk twin:", r); e = 1
for r in ex:
    if r.startswith("*") or len(r.split()) < 2 or re.fullmatch(r"(rtk )?\w+ \*", r):
        print("excluded too broad:", r); e = 1
    if "*" in r[:-1] and not OK_INNER.match(r):
        print("excluded has inner *:", r); e = 1
    if not r.startswith("rtk ") and "rtk " + r not in ex:
        print("exclusion has no rtk twin:", r); e = 1
sys.exit(e)
PY
}
lint_settings "$P/templates/settings.json" && ok "settings template lint" || bad "settings template lint"
python3 - "$P/templates/settings.json" "$T/broken-settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["sandbox"]["excludedCommands"].remove("rtk git push *"); json.dump(d, open(sys.argv[2], "w"))
PY
expect "settings lint fails on a missing rtk twin" 1 lint_settings "$T/broken-settings.json"
python3 -c "
import json; d = json.load(open('$P/templates/settings.json')); d['permissions']['deny'].remove('Bash(rtk gh pr merge:*)'); json.dump(d, open('$T/broken2.json', 'w'))"
expect "settings lint fails on a missing rtk deny twin" 1 lint_settings "$T/broken2.json"
python3 -c "
import json; s = json.load(open('$P/templates/settings.json'))['sandbox']; assert s['enabled'] is True and s['allowUnsandboxedCommands'] is False" && ok "strict sandbox: allowUnsandboxedCommands false" || bad "strict sandbox key missing"
# deny check runs in the MAIN checkout too, and sees through the rtk prefix
pm() { printf '{"cwd":"%s","tool_input":{"command":%s}}' "$T" "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")" | $H pre-bash; }
expect "main checkout denies rtk gh pr merge" 2 pm 'rtk gh pr merge 1'
expect "main checkout denies rtk git push origin main" 2 pm 'rtk git push origin main'
expect "main checkout denies rtk proxy git push origin main" 2 pm 'rtk proxy git push origin main'
expect "main checkout denies plain gh pr merge" 2 pm 'gh pr merge 1'
expect "main checkout denies cd x && rtk gh pr merge" 2 pm 'cd x && rtk gh pr merge 1'
expect "main checkout allows rtk git push origin ticket/001" 0 pm 'rtk git push origin ticket/001'
expect "main checkout allows echo rtk gh pr merge" 0 pm 'echo rtk gh pr merge'
expect "main checkout allows push then pr create --base main" 0 pm 'git push -u origin ticket/001 && gh pr create --base main'
expect "main checkout allows the rtk form of push then --base main" 0 pm 'rtk git push -u origin ticket/001 && rtk gh pr create --base main'
# the PR body file is the one path outside the worktree Claude may write
SD="$T/.git/coding-workflow/state"; mkdir -p "$SD"
expect "pre-edit allows the PR body file in the state dir" 0 sh -c "echo '$(j "$W" "$SD/001.pr.md")' | $H pre-edit"
expect "pre-edit still blocks other state files" 2 sh -c "echo '$(j "$W" "$SD/001.json")' | $H pre-edit"
expect "pre-edit blocks another ticket's PR body" 2 sh -c "echo '$(j "$W" "$SD/002.pr.md")' | $H pre-edit"
# cw pr: stub git (push only) and stub gh (stateful), real git for the rest
mkdir -p "$T/bin"; REAL_GIT=$(command -v git); : > "$T/git.log"; : > "$T/gh.log"; rm -f "$T/gh.created"
printf '#!/bin/sh\nif [ "$1" = push ]; then echo "git $*" >> "%s/git.log"; exit 0; fi\nexec %s "$@"\n' "$T" "$REAL_GIT" > "$T/bin/git"
cat > "$T/bin/gh" <<GH
#!/bin/sh
echo "gh \$*" >> "$T/gh.log"
case "\$1 \$2" in
  "auth status") [ "\${GHAUTH:-ok}" = ok ] && echo "Logged in to github.com account t (/h/.config/gh/hosts.yml)" || { echo "You are not logged into any GitHub hosts" >&2; exit 1; } ;;
  "pr list") [ -f "$T/gh.listfail" ] && { echo "HTTP 502" >&2; exit 1; }; if [ -f "$T/gh.created" ]; then echo '[{"number":7,"url":"https://example.test/pull/7"}]'; else echo '[]'; fi ;;
  "pr edit") [ -f "$T/gh.editfail" ] && { echo "HTTP 500" >&2; exit 1; }; exit 0 ;;
  "pr create") if [ -s "$T/gh.createfail" ]; then k=\$(cat "$T/gh.createfail"); echo \$((k - 1)) > "$T/gh.createfail"; [ "\$k" -le 1 ] && rm -f "$T/gh.createfail"; [ -f "$T/gh.createlost" ] && touch "$T/gh.created"; echo "HTTP 502: Bad Gateway" >&2; exit 1; fi; touch "$T/gh.created"; echo "https://example.test/pull/7" ;;
  "pr view") [ -f "$T/gh.viewfail" ] && { echo "HTTP 502" >&2; exit 1; }; cat "$T/gh.live" 2>/dev/null; exit 0 ;;
esac
GH
chmod +x "$T/bin/git" "$T/bin/gh"
printf '# 012: pr demo\nBlocked by: none\nBuilder: claude\nIssue: #12\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > "$T/docs/tickets/012-pr.md"
o=$(python3 "$P/scripts/lint-tickets.py" docs/tickets 2>&1) && ok "ticket lint accepts Issue line" || bad "ticket lint rejects Issue line: $o"
cwx() { (cd "$T" && PATH="$T/bin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" "$@" $([ "$1" = review ] && echo --cross-vendor) 2>&1); }   # these review cases test the cross-vendor routes
expect "cw pr without a body file fails clearly" 1 cwx pr 012
cwx pr 012 2>&1 | grep -q "012.pr.md" && ok "cw pr names the missing body file" || bad "cw pr missing-body message"
printf '## Summary\nx\n' > "$SD/012.pr.md"
git branch ticket/012 HEAD; S12=$(git rev-parse ticket/012)
o=$(cwx pr 012); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'https://example.test/pull/7' && ok "cw pr prints the PR URL" || bad "cw pr: rc=$rc $o"
grep -q "^git push origin $S12:refs/heads/ticket/012$" "$T/git.log" && ok "cw pr pushes the validated commit to refs/heads/ticket/012 without -u (sandbox protects .git/config)" || bad "push: $(cat "$T/git.log")"
grep -q "^gh pr create --base main --head ticket/012 --title 012: pr demo --body-file $SD/012.pr.md$" "$T/gh.log" && ok "cw pr create args: base, head, title, body-file" || bad "pr create: $(cat "$T/gh.log")"
[ "$(grep -c 'Closes #12' "$SD/012.pr.md")" = 1 ] && ok "cw pr appends Closes #12" || bad "Closes line: $(cat "$SD/012.pr.md")"
o=$(cwx pr 012); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'https://example.test/pull/7' && [ "$(grep -c '^gh pr create' "$T/gh.log")" = 1 ] && ok "cw pr rerun prints the existing URL, creates nothing" || bad "cw pr rerun: rc=$rc $o"
[ "$(grep -c 'Closes #12' "$SD/012.pr.md")" = 1 ] && ok "cw pr rerun does not duplicate Closes" || bad "Closes duplicated"
python3 -c "
import json; s = json.load(open('$SD/012.json')); assert s['pr'] == 7 and s['pr_url'] == 'https://example.test/pull/7', s" && ok "cw pr stores pr number and url" || bad "cw pr state"
: > "$T/git.log"; : > "$T/gh.log"
o=$(GHAUTH=no cwx pr 012); rc=$?
[ $rc -ne 0 ] && echo "$o" | grep -q -- '--insecure-storage' && ok "cw pr without gh auth names the one-time fix" || bad "cw pr no-auth: rc=$rc $o"
[ ! -s "$T/git.log" ] && ! grep -q '^gh pr create' "$T/gh.log" && ok "cw pr without gh auth pushes and creates nothing" || bad "no-auth side effects: $(cat "$T/git.log" "$T/gh.log")"
# sim-run 2: a GitHub outage during gh pr create is waited out; a create that landed although gh failed is found, not repeated
rm -f "$T/gh.created"; echo 2 > "$T/gh.createfail"; : > "$T/gh.log"; o=$(CW_GH_WAIT=20 cwx pr 012); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'https://example.test/pull/7' && [ "$(grep -c '^gh pr create' "$T/gh.log")" = 3 ] && ok "cw pr retries gh pr create through a GitHub outage" || bad "pr create outage: rc=$rc $o"
rm -f "$T/gh.created"; echo 1 > "$T/gh.createfail"; touch "$T/gh.createlost"; : > "$T/gh.log"; o=$(CW_GH_WAIT=20 cwx pr 012); rc=$?; rm -f "$T/gh.createlost"
[ $rc = 0 ] && echo "$o" | grep -q 'https://example.test/pull/7' && [ "$(grep -c '^gh pr create' "$T/gh.log")" = 1 ] && ok "a PR created although gh failed is found, not created twice" || bad "pr create lost reply: rc=$rc $o $(cat "$T/gh.log")"
echo 99 > "$T/gh.createfail"; rm -f "$T/gh.created"; o=$(CW_GH_WAIT=1 cwx pr 012); rc=$?; rm -f "$T/gh.createfail"
[ $rc != 0 ] && echo "$o" | grep -q '502' && ok "an outage longer than CW_GH_WAIT stops cw pr with the error" || bad "pr create long outage: rc=$rc $o"
touch "$T/gh.created"
# 029: cw pr sets the version to one patch above origin/main, commits only that, and adds nothing on a rerun
mkdir -p "$T/vbin"; cp "$T/bin/gh" "$T/vbin/gh"; rm -f "$T/gh.created"
pvfix() { # dir plugin(yes|no): a repo with a bare origin, main at 0.2.14, ticket/040 branched when main was at 0.2.12
  d=$1; rm -rf "$d" "$d.git"; git init -q --bare -b main "$d.git"; git init -q -b main "$d"; git -C "$d" config user.email t@t; git -C "$d" config user.name t
  git -C "$d" remote add origin "$d.git"; mkdir -p "$d/docs/tickets" "$d/scripts"; echo a > "$d/scripts/a.sh"
  [ "$2" = yes ] && { mkdir -p "$d/.claude-plugin"; printf '{\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$d/.claude-plugin/plugin.json"; }
  [ "$2" = nested ] && { mkdir -p "$d/.claude-plugin"; printf '{\n  "dependencies": [{"name": "d", "version": "1"}],\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$d/.claude-plugin/plugin.json"; }
  printf '# 040: ver demo\nBlocked by: none\nBuilder: claude\n## Data shape\nx\n## Delivers\nx\n## May edit\n- scripts/\n## Must not touch\nx\n## Check\nx\n' > "$d/docs/tickets/040-v.md"
  git -C "$d" add -A; git -C "$d" commit -qm base; git -C "$d" push -q origin main
  git -C "$d" worktree add -q -b ticket/040 "$d/.worktrees/ticket-040" main; echo b >> "$d/.worktrees/ticket-040/scripts/a.sh"; git -C "$d/.worktrees/ticket-040" commit -qam work
  [ "$2" != no ] && { sed -i 's/0.2.12/0.2.14/' "$d/.claude-plugin/plugin.json"; git -C "$d" commit -qam "main moves"; git -C "$d" push -q origin main; }
  mkdir -p "$d/.git/coding-workflow/state"; printf '## Summary\nx\n' > "$d/.git/coding-workflow/state/040.pr.md"
}
pvcw() { (cd "$1" && PATH="$T/vbin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" pr 040 2>&1); }
pvfix "$T/pv" yes; o=$(pvcw "$T/pv"); rc=$?
[ $rc = 0 ] && [ "$(git --git-dir="$T/pv.git" show ticket/040:.claude-plugin/plugin.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])')" = 0.2.15 ] && ok "cw pr pushes plugin.json at main's version plus one patch" || bad "cw pr version: rc=$rc $o"
[ "$(git --git-dir="$T/pv.git" log -1 --format=%s ticket/040)" = "Version 0.2.15" ] && [ "$(git --git-dir="$T/pv.git" show --stat --format= ticket/040 | grep -c '|')" = 1 ] && ok "cw pr commits only the version change, message 'Version 0.2.15'" || bad "version commit: $(git --git-dir="$T/pv.git" show --stat ticket/040)"
tip=$(git -C "$T/pv" rev-parse ticket/040); o=$(pvcw "$T/pv"); rc=$?
[ $rc = 0 ] && [ "$(git -C "$T/pv" rev-parse ticket/040)" = "$tip" ] && ok "a second cw pr adds no commit" || bad "second cw pr: rc=$rc $o"
echo '{"name": "x", "version": "9.9.9"}' > "$T/pv/.worktrees/ticket-040/.claude-plugin/plugin.json"; o=$(pvcw "$T/pv"); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'uncommitted' && [ "$(git -C "$T/pv" rev-parse ticket/040)" = "$tip" ] && ok "cw pr refuses a manifest with uncommitted changes" || bad "dirty manifest: rc=$rc $o"
git -C "$T/pv/.worktrees/ticket-040" checkout -q -- .claude-plugin/plugin.json; git -C "$T/pv/.worktrees/ticket-040" checkout -q --detach
o=$(pvcw "$T/pv"); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'ticket/040 checked out' && ok "cw pr refuses a worktree not on ticket/040" || bad "detached: rc=$rc $o"
git -C "$T/pv/.worktrees/ticket-040" checkout -q ticket/040
pvfix "$T/pn" no; o=$(pvcw "$T/pn"); rc=$?
[ $rc = 0 ] && [ "$(git --git-dir="$T/pn.git" log -1 --format=%s ticket/040)" = work ] && ok "cw pr with no plugin.json pushes with no version commit" || bad "no plugin.json: rc=$rc $o"
# 030: cw pr writes the Spec compliance line from the state file, replaces an older one and refuses a stale fingerprint
# test-only: seed the state file through cwlib; cw status set refuses the reviewer-owned spec_* keys
seed() { (cd "$1" && python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;L.update('.', sys.argv[1], **dict(a.split('=', 1) for a in sys.argv[2:]))" "${@:2}"); }
pvstate() { seed "$1" 040 "${@:2}"; }
pvfp() { FPDIR="$1/.worktrees/ticket-040" fpl "$(git -C "$1/.worktrees/ticket-040" merge-base main HEAD)"; }
pvfix "$T/ps" yes; rm -f "$T/gh.created"; PB="$T/ps/.git/coding-workflow/state/040.pr.md"; FP=$(pvfp "$T/ps")
pvcw "$T/ps" >/dev/null; [ "$(grep -c '^Spec compliance' "$PB")" = 0 ] && ok "cw pr with no recorded verdict leaves the body alone" || bad "line without verdict: $(cat "$PB")"
rm -f "$T/gh.created"; pvfix "$T/ps" yes; printf '## Summary\nx\n\nSpec compliance: pass %s\n' "$FP" > "$PB"; pvcw "$T/ps" >/dev/null
[ "$(grep -c '^Spec compliance' "$PB")" = 0 ] && ! grep -q 'Spec compliance' "$T/gh.log" && ok "cw pr drops a Spec compliance line the session wrote when no verdict is recorded" || bad "forged line kept: $(cat "$PB")"
rm -f "$T/gh.created"; pvfix "$T/ps" yes; pvstate "$T/ps" spec_verdict=pass spec_fingerprint="$FP"; o=$(pvcw "$T/ps"); rc=$?
[ $rc = 0 ] && [ "$(grep -c '^Spec compliance' "$PB")" = 1 ] && grep -qx "Spec compliance: pass $FP" "$PB" && ok "cw pr writes 'Spec compliance: pass <fingerprint>' into the body" || bad "pr pass line: rc=$rc $o $(cat "$PB")"
pvstate "$T/ps" spec_verdict=fail spec_fingerprint="$FP" spec_reasons="no test for the edge case"; pvcw "$T/ps" >/dev/null
[ "$(grep -c '^Spec compliance' "$PB")" = 1 ] && grep -qx 'Spec compliance: fail: no test for the edge case' "$PB" && ok "cw pr replaces an older Spec compliance line" || bad "pr replace line: $(cat "$PB")"
grep -q '^gh pr edit' "$T/gh.log" && ok "cw pr updates the PR body when the line changes" || bad "no pr edit after a changed line: $(tail -3 "$T/gh.log")"
: > "$T/gh.log"; printf 'Summary\nA remote edit\n' > "$T/gh.live"; pvcw "$T/ps" >/dev/null
grep -q "^gh pr edit 7 --body-file $T/ps/.git/coding-workflow/state/040.pr.live.md$" "$T/gh.log" && grep -qx 'A remote edit' "$T/ps/.git/coding-workflow/state/040.pr.live.md" && grep -qx 'Spec compliance: fail: no test for the edge case' "$T/ps/.git/coding-workflow/state/040.pr.live.md" && ok "cw pr puts a lost verdict line back into the live PR body and keeps the remote edit" || bad "live body repair: $(cat "$T/gh.log") $(cat "$T/ps/.git/coding-workflow/state/040.pr.live.md" 2>&1)"
: > "$T/gh.log"; printf 'Summary\nSpec compliance: fail: no test for the edge case\n' > "$T/gh.live"; pvcw "$T/ps" >/dev/null
! grep -q '^gh pr edit' "$T/gh.log" && ok "cw pr leaves a live body that has the right line alone" || bad "live body edited: $(cat "$T/gh.log")"
: > "$T/gh.log"; printf 'Summary\nA remote edit\nSpec compliance: fail: no test for the edge case\n' > "$T/gh.live"; pvstate "$T/ps" spec_verdict=pass spec_fingerprint="$FP"; pvcw "$T/ps" >/dev/null
grep -q "^gh pr edit 7 --body-file $T/ps/.git/coding-workflow/state/040.pr.live.md$" "$T/gh.log" && grep -qx 'A remote edit' "$T/ps/.git/coding-workflow/state/040.pr.live.md" && grep -qx "Spec compliance: pass $FP" "$T/ps/.git/coding-workflow/state/040.pr.live.md" && ok "a changed verdict replaces only that line in the live body and keeps the remote edit" || bad "line-only edit: $(cat "$T/gh.log")"
: > "$T/gh.log"; touch "$T/gh.viewfail"; pvstate "$T/ps" spec_verdict=fail spec_fingerprint="$FP" spec_reasons="again"; o=$(pvcw "$T/ps"); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'not touched' && ! grep -q '^gh pr edit' "$T/gh.log" && ok "cw pr leaves the PR body alone when the live body cannot be read" || bad "view failure: rc=$rc $o $(cat "$T/gh.log")"
rm -f "$T/gh.live" "$T/gh.viewfail"
pvfix "$T/pt" yes; rm -f "$T/gh.created"; pvstate "$T/pt" spec_verdict=pass spec_fingerprint=0123456789abcdef0123456789abcdef01234567; o=$(pvcw "$T/pt"); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi 'stale' && ! git --git-dir="$T/pt.git" rev-parse -q --verify ticket/040 >/dev/null && ok "cw pr refuses a stale fingerprint and pushes nothing" || bad "stale fingerprint: rc=$rc $o"
# an empty recorded fingerprint is a recorded one: cw pr still checks the branch against it
pvfix "$T/pe" yes; rm -f "$T/gh.created"; pvstate "$T/pe" spec_verdict=pass spec_fingerprint=; o=$(pvcw "$T/pe"); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi 'stale' && ! git --git-dir="$T/pe.git" rev-parse -q --verify ticket/040 >/dev/null && ok "cw pr refuses a branch with a diff after an empty recorded fingerprint" || bad "empty fingerprint: rc=$rc $o"
# the version cw pr sets is the top-level one, whatever the key order
pvfix "$T/pvn" nested; rm -f "$T/gh.created"; o=$(pvcw "$T/pvn"); rc=$?
[ $rc = 0 ] && [ "$(git --git-dir="$T/pvn.git" show ticket/040:.claude-plugin/plugin.json | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d["version"],d["dependencies"][0]["version"])')" = "0.2.15 1" ] && ok "cw pr sets the top-level version and leaves a nested version before it alone" || bad "nested version: rc=$rc $o"
pvfix "$T/pvc" yes; rm -f "$T/gh.created"
printf '{\r\n  "name": "x",\r\n  "version": "0.2.12"\r\n}\r\n' > "$T/pvc/.worktrees/ticket-040/.claude-plugin/plugin.json"; git -C "$T/pvc/.worktrees/ticket-040" commit -qam "crlf manifest"
o=$(pvcw "$T/pvc"); rc=$?; git --git-dir="$T/pvc.git" show ticket/040:.claude-plugin/plugin.json > "$T/pvc.json"
[ $rc = 0 ] && grep -q '"version": "0.2.15"' "$T/pvc.json" && [ "$(grep -c $'\r' "$T/pvc.json")" = 4 ] && ok "cw pr keeps CRLF line endings when it sets the version" || bad "crlf version: rc=$rc $o $(od -c "$T/pvc.json")"
# 040: cw pr pushes the commit it validated; a commit that lands meanwhile makes it refuse (the shim commits right after the version fetch)
mkdir -p "$T/lbin"; cp "$T/bin/gh" "$T/lbin/gh"
printf '#!/bin/sh\n%s "$@"; rc=$?\nif [ "$1" = fetch ] && [ -n "${LATE:-}" ]; then %s -C "$LATE" commit -q --allow-empty -m late; fi\nexit $rc\n' "$REAL_GIT" "$REAL_GIT" > "$T/lbin/git"; chmod +x "$T/lbin/git"
pvfix "$T/plate" yes; rm -f "$T/gh.created"
o=$(cd "$T/plate" && LATE="$T/plate/.worktrees/ticket-040" PATH="$T/lbin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" pr 040 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi 'moved' && ! git --git-dir="$T/plate.git" rev-parse -q --verify ticket/040 >/dev/null && ok "cw pr refuses when a commit lands after it validated, and pushes nothing" || bad "late commit: rc=$rc $o"
# 040: cw pr and cw review share a per-ticket lock; cw pr re-reads the recorded verdict under it
pvfix "$T/pl" yes; rm -f "$T/gh.created" "$T/lock.held"; PBL="$T/pl/.git/coding-workflow/state/040.pr.md"; pvstate "$T/pl" spec_verdict=pass spec_fingerprint="$(pvfp "$T/pl")"
python3 - "$T/pl/.git/coding-workflow/state" "$T/lock.held" <<'PY' &
import fcntl, json, sys, time
d, mark = sys.argv[1:]
f = open(d + "/040.lock", "w"); fcntl.flock(f, fcntl.LOCK_EX); open(mark, "w").close()
time.sleep(1.5)  # a review in progress: it records a fail, then lets go
s = json.load(open(d + "/040.json")); s.update(spec_verdict="fail", spec_reasons="a concurrent review failed it"); json.dump(s, open(d + "/040.json", "w"))
PY
HP=$!; while [ ! -e "$T/lock.held" ]; do sleep 0.05; done
o=$(pvcw "$T/pl"); rc=$?; wait $HP
[ $rc = 0 ] && grep -qx 'Spec compliance: fail: a concurrent review failed it' "$PBL" && ! grep -q 'Spec compliance: pass' "$PBL" && ok "cw pr waits for a concurrent cw review and writes the verdict it recorded, never an older pass" || bad "lock: rc=$rc $o $(cat "$PBL")"
# 040: a first verdict on a PR whose state predates pr_body_core replaces only the Spec compliance line of the live body
pvfix "$T/pc" yes; touch "$T/gh.created"; PBC="$T/pc/.git/coding-workflow/state/040.pr.md"; printf '## Summary\nx\n\n' > "$PBC"; DC=$(sha256sum "$PBC" | cut -d' ' -f1)
pvstate "$T/pc" pr=7 pr_body="$DC" spec_verdict=pass spec_fingerprint="$(pvfp "$T/pc")"; : > "$T/gh.log"; printf 'Summary\nA remote edit\n' > "$T/gh.live"; pvcw "$T/pc" >/dev/null
LV="$T/pc/.git/coding-workflow/state/040.pr.live.md"
grep -q "^gh pr edit 7 --body-file $LV$" "$T/gh.log" && grep -qx 'A remote edit' "$LV" && grep -q '^Spec compliance: pass ' "$LV" && ok "a first verdict on a PR without pr_body_core replaces only the Spec compliance line of the live body" || bad "no pr_body_core: $(cat "$T/gh.log") $(cat "$LV" 2>&1)"
rm -f "$T/gh.live" "$T/gh.created"
# cw review: stub node, fake companions (1.0.10 must beat 1.0.9)
for v in 1.0.9 1.0.10; do mkdir -p "$T/home/.claude/plugins/cache/openai-codex/codex/$v/scripts"; : > "$T/home/.claude/plugins/cache/openai-codex/codex/$v/scripts/codex-companion.mjs"; done
cat > "$T/nodejson.py" <<'PYJ'
import json, os
so = os.environ.get("SPEC_OUT")  # the entries of next_steps, one per line, a "- " bullet optional; unset: a pass
steps = ["spec: pass"] if so is None else [s[2:] if s.startswith("- ") else s for s in so.split("\n") if s]
LIMIT = "You've hit your usage limit. Upgrade to Pro, or try again at 4:15 PM."
if os.environ.get("NODE_LIMIT_RAW"):
    print(json.dumps({"review": "Adversarial Review", "result": None, "parseError": "bad json", "rawOutput": LIMIT}))
elif os.environ.get("NODE_RAW"):
    print(json.dumps({"review": "Adversarial Review", "result": None, "parseError": "bad json", "rawOutput": "- spec: pass"}))
else:
    f = {"severity": "low", "title": "stub finding", "file": "src/x.py", "line_start": 3, "body": "stub body"}
    print(json.dumps({"review": "Adversarial Review", "result": {"verdict": "approve", "summary": "stub", "findings": [f], "next_steps": steps}}))
PYJ
cat > "$T/bin/node" <<NODE
#!/bin/sh
echo "node \$*" >> "$T/node.log"
case "\$*" in *adversarial-review*) [ -z "\${NODE_LIMIT:-}" ] || { echo "You've hit your usage limit. Upgrade to Pro, or try again at 4:15 PM." >&2; exit 1; }; [ -z "\${NODE_COMMIT:-}" ] || { echo moved > "\$NODE_COMMIT/src/moved2.py"; git -C "\$NODE_COMMIT" add src; git -C "\$NODE_COMMIT" commit -q -m moved2; }; python3 "$T/nodejson.py"; exit \${NODE_RC:-0};; esac
echo "REVIEW OUT in \$(pwd)"
exit \${NODE_RC:-0}
NODE
chmod +x "$T/bin/node"
r1() { python3 -c "import json;print(json.load(open('$SD/001.json')).get('$1',''))"; }
: > "$T/node.log"; want=$(git -C "$W" merge-base main HEAD); comp="$T/home/.claude/plugins/cache/openai-codex/codex/1.0.10/scripts/codex-companion.mjs"
o=$(cwx review 001); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'stub finding' && echo "$o" | grep -q 'stub body' && ok "cw review prints the findings in readable form" || bad "cw review: rc=$rc $o"
[ "$(grep -c '^node ' "$T/node.log")" = 1 ] && grep -q "^node $comp adversarial-review --json --wait --base $want " "$T/node.log" && ! grep -q "^node $comp review " "$T/node.log" && ok "cw review of a Claude build calls the companion once: adversarial-review, never review then adversarial-review" || bad "one call: $(cat "$T/node.log")"
grep -q 'Code review' "$T/node.log" && grep -q 'GLOSSARY.md' "$T/node.log" && grep -q 'May edit' "$T/node.log" && grep -q 'Spec compliance' "$T/node.log" && ok "the one focus asks for the code review (correctness, naming, scope) and the spec verdict" || bad "one focus: $(cat "$T/node.log")"
! grep -q -- '--effort' "$T/node.log" && ok "cw review never passes --effort: the companion's review commands take none (it would join the focus text)" || bad "effort passed: $(cat "$T/node.log")"
: > "$T/node.log"; cwx review 001 --adversarial "auth flow" >/dev/null
[ "$(grep -c '^node ' "$T/node.log")" = 1 ] && grep -q "^node $comp adversarial-review --json --wait --base $want .*Spec compliance.*auth flow" "$T/node.log" && [ "$(r1 spec_verdict)" = pass ] && ok "cw review --adversarial adds the focus to the one call and still records the verdict" || bad "adversarial args: $(cat "$T/node.log") verdict=$(r1 spec_verdict)"
(cd "$T" && NODE_RC=3 PATH="$T/bin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" review 001 --cross-vendor >/dev/null 2>&1); [ $? = 3 ] && ok "cw review exits with the companion's code" || bad "cw review exit code"
o=$(cd "$T" && PATH="$T/bin:$PATH" HOME="$T/nohome" python3 "$P/scripts/cw" review 001 --cross-vendor 2>&1); rc=$?
[ $rc -ne 0 ] && echo "$o" | grep -q 'codex-companion' && ok "cw review without a companion fails clearly" || bad "no companion: rc=$rc $o"
# 030/040: the one review call records verdict, reasons and fingerprint
wfp() { FPDIR="$W" fpl "$(git -C "$W" merge-base main HEAD)"; }
wcommit() { echo "$1" > "$W/src/spec$1.py"; git -C "$W" add src; git -C "$W" commit -qm "spec$1"; }
H0=$(git -C "$W" rev-parse HEAD); : > "$T/node.log"; o=$(cwx review 001); rc=$?
[ $rc = 0 ] && [ "$(r1 spec_verdict)" = pass ] && [ "$(r1 spec_fingerprint)" = "$(wfp)" ] && [ -n "$(wfp)" ] && ok "cw review records a pass with the fingerprint of the diff" || bad "spec pass: rc=$rc verdict=$(r1 spec_verdict) fp=$(r1 spec_fingerprint) want=$(wfp) $o"
[ "$(grep -c '^node ' "$T/node.log")" = 1 ] && grep -q "^node $comp adversarial-review --json --wait --base $want .*docs/tickets/001-demo.md.*docs/specs/demo.md.*spec: fail: <reasons" "$T/node.log" && ok "the one call names the ticket, the spec and the final line" || bad "spec pass args: $(cat "$T/node.log")"
echo "$o" | grep -q 'stub finding' && echo "$o" | grep -q 'spec compliance: pass' && ok "cw review prints the findings and the verdict" || bad "spec pass output: $o"
# 040: the first review is full; a later one of the same ticket gets the previous findings and the diff since the last reviewed commit
! grep -q 'Previous review findings' "$T/node.log" && ! grep -q 'since the last reviewed commit' "$T/node.log" && ok "the first review of a ticket is a full review" || bad "first review not full: $(cat "$T/node.log")"
[ "$(r1 spec_tip)" = "$(git -C "$W" rev-parse HEAD)" ] && grep -q 'stub finding' <<<"$(r1 spec_findings)" && ok "a recorded review keeps its findings and reviewed commit in the state" || bad "spec_findings/spec_tip: $(r1 spec_tip) $(r1 spec_findings)"
o=$(cd "$T" && python3 "$P/scripts/cw" status set 001 spec_findings=x 2>&1); rc=$?; [ $rc != 0 ] && echo "$o" | grep -q 'spec_findings' && ok "cw status set refuses spec_findings" || bad "status set spec_findings: rc=$rc $o"
wcommit 41; : > "$T/node.log"; o=$(cwx review 001); rc=$?
[ $rc = 0 ] && [ "$(grep -c '^node ' "$T/node.log")" = 1 ] && grep -q 'Previous review findings' "$T/node.log" && grep -q 'stub finding' "$T/node.log" && grep -q 'since the last reviewed commit' "$T/node.log" && grep -q 'src/spec41.py' "$T/node.log" && ok "the second review passes the previous findings and the diff since the last reviewed commit" || bad "second review: rc=$rc $(cat "$T/node.log")"
grep -q 'spec: fail: <reasons' "$T/node.log" && [ "$(r1 spec_fingerprint)" = "$(wfp)" ] && ok "the second review still ends with the spec verdict and its fingerprint covers the whole ticket diff" || bad "second review verdict: $(r1 spec_fingerprint) $(wfp)"
seed "$T" 001 spec_tip=0123456789abcdef0123456789abcdef01234567; : > "$T/node.log"; cwx review 001 >/dev/null
! grep -q 'Previous review findings' "$T/node.log" && ok "a reviewed commit that is not an ancestor of HEAD (restack, rebase) gets a full review" || bad "non-ancestor tip: $(cat "$T/node.log")"
git -C "$W" reset -q --hard "$H0"; seed "$T" 001 spec_tip= spec_findings=
SPEC_OUT='- spec: fail: no test for the empty case' cwx review 001 >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(r1 spec_verdict)" = fail ] && [ "$(r1 spec_reasons)" = "no test for the empty case" ] && [ "$(r1 phase)" = fixing ] && ok "a fail verdict records the reasons, sets phase=fixing and exits 0" || bad "spec fail: rc=$rc $(r1 spec_verdict) '$(r1 spec_reasons)' $(r1 phase)"
SPEC_OUT='- spec: fail: no test for the empty case' cwx review 001 >/dev/null; [ "$(r1 phase)" = fixing ] && ok "the same diff failing again is not a second fix attempt" || bad "same fp twice: $(r1 phase)"
wcommit 1; o=$(SPEC_OUT='- spec: fail: still no test' cwx review 001); [ "$(r1 phase)" = blocked-review ] && echo "$o" | grep -q 'blocked' && echo "$o" | grep -q '1 fix attempt' && [ "$(r1 notify_pending)" = "[]" ] && ok "the second failing verdict (1 fix attempt) is phase=blocked-review, notified, and cw review says so" || bad "fix 1: $(r1 phase) $o"
HC=$(git -C "$W" rev-parse HEAD); BR=$(git -C "$W" branch --show-current); seed "$T" 001 phase=review spec_verdict=none spec_failed=; o=$(NODE_COMMIT=$W cwx review 001); rc=$?; git -C "$W" checkout -q -B "$BR" "$HC"
[ $rc != 0 ] && echo "$o" | grep -q 'moved' && [ "$(r1 spec_verdict)" = none ] && ok "a commit while the Codex spec pass runs records nothing" || bad "codex branch moved: rc=$rc $(r1 spec_verdict) $o"
seed "$T" 001 phase=review spec_failed=
SPEC_OUT= cwx review 001 >/dev/null; [ "$(r1 spec_verdict)" = fail ] && [ -n "$(r1 spec_reasons)" ] && [ "$(r1 phase)" = fixing ] && ok "no final spec line counts as a fail with a reason" || bad "no spec line: $(r1 spec_verdict) '$(r1 spec_reasons)' $(r1 phase)"
seed "$T" 001 phase=review spec_failed=; SPEC_OUT='- `spec: pass`' cwx review 001 >/dev/null; [ "$(r1 spec_verdict)" = pass ] && [ "$(r1 spec_fingerprint)" = "$(wfp)" ] && ok "a pass line in backticks parses" || bad "backtick pass: $(r1 spec_verdict)"
SPEC_OUT=$'- spec: fail: gaps\n- spec: pass' cwx review 001 >/dev/null; [ "$(r1 spec_verdict)" = pass ] && ok "the last entry of Next steps is the verdict" || bad "last entry: $(r1 spec_verdict)"
seed "$T" 001 phase=review spec_failed=; NODE_RAW=1 cwx review 001 >/dev/null
[ "$(r1 spec_verdict)" = fail ] && ok "a pass line in Codex's raw fallback (no structured Verdict header) is not a verdict" || bad "pass quoted in raw output: $(r1 spec_verdict)"
seed "$T" 001 phase=review spec_failed=; export SPEC_OUT='- spec: fail: x'; HA=$(git -C "$W" rev-parse HEAD); cwx review 001 >/dev/null
unset SPEC_OUT; wcommit 7; cwx review 001 >/dev/null; git -C "$W" reset -q --hard "$HA"; SPEC_OUT='- spec: fail: x' cwx review 001 >/dev/null
[ "$(r1 phase)" = fixing ] && ok "going back to the failing diff after a pass on another one is not a second attempt" || bad "revisited diff: $(r1 phase)"
seed "$T" 001 phase=review spec_failed=
seed "$T" 001 phase=review spec_failed=; SPEC_OUT=$'- spec: pass\n- spec: maybe' cwx review 001 >/dev/null
[ "$(r1 spec_verdict)" = fail ] && ok "a malformed last spec line is a fail, whatever pass line came before it" || bad "malformed last line: $(r1 spec_verdict)"
SPEC_OUT='- spec: pass: with extra words' cwx review 001 >/dev/null; [ "$(r1 spec_verdict)" = fail ] && ok "'spec: pass' with extra words is not a pass" || bad "pass with extras: $(r1 spec_verdict)"
seed "$T" 001 phase=review spec_failed=
: > "$T/node.log"; echo x > "$W/src/dirty.py"; o=$(cwx review 001); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'uncommitted' && [ ! -s "$T/node.log" ] && ok "cw review refuses a worktree with uncommitted files and calls nobody" || bad "dirty review: rc=$rc $o $(cat "$T/node.log")"
rm "$W/src/dirty.py"; git -C "$W" reset -q --hard "$H0"; git -C "$W" clean -qfd src
# a merge left half done (035: the worktree stayed in a merge and the review covered the old commit)
: > "$T/node.log"; MH="$(git -C "$W" rev-parse --absolute-git-dir)/MERGE_HEAD"; git -C "$W" rev-parse HEAD > "$MH"; o=$(cwx review 001); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'merge in progress' && echo "$o" | grep -q 'merge --abort' && [ ! -s "$T/node.log" ] && ok "cw review refuses a worktree in the middle of a merge and says how to get out" || bad "half merge review: rc=$rc $o"
o=$(cd "$T" && PATH="$T/bin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" pr 001 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'merge in progress' && ok "cw pr refuses a worktree in the middle of a merge" || bad "half merge pr: rc=$rc $o"
rm -f "$MH"
# 040: cw review refuses unless the worktree has ticket/001 checked out
BR=$(git -C "$W" branch --show-current); git -C "$W" checkout -q --detach; : > "$T/node.log"; o=$(cwx review 001); rc=$?; git -C "$W" checkout -q "$BR"
[ $rc != 0 ] && echo "$o" | grep -q 'ticket/001 checked out' && [ ! -s "$T/node.log" ] && ok "cw review refuses a worktree that has not ticket/001 checked out, and calls nobody" || bad "detached review: rc=$rc $o $(cat "$T/node.log")"
seed "$T" 001 phase=review spec_failed=
# 040: a fallback fail reason of a ticket without Spec: says the review used the ticket alone
sed -i '/^Spec:/d' "$W/docs/tickets/001-demo.md"; git -C "$W" commit -qam "no spec"; SPEC_OUT= cwx review 001 >/dev/null
[ "$(r1 spec_verdict)" = fail ] && r1 spec_reasons | grep -q 'ticket alone' && ok "a fallback fail reason names that the review used the ticket alone (no Spec: line)" || bad "no-spec reason: $(r1 spec_reasons)"
git -C "$W" reset -q --hard "$H0"; seed "$T" 001 phase=review spec_failed=
# cw review: the vendor that did not build reviews (031 was reviewed by its own builder)
mkdir -p "$T/clbin"; printf '#!/bin/sh\necho "args $*" >> "%s/claude.log"; echo "pwd $(pwd)" >> "%s/claude.log"; echo "env CLAUDECODE=${CLAUDECODE:-unset}" >> "%s/claude.log"; cat >> "%s/claude.log"; echo "CLAUDE REVIEW"; [ -z "${CLAUDE_SPEC:-}" ] || echo "$CLAUDE_SPEC"; [ -z "${CLAUDE_COMMIT:-}" ] || { echo moved > "$CLAUDE_COMMIT/src/moved.py"; git -C "$CLAUDE_COMMIT" add src; git -C "$CLAUDE_COMMIT" commit -q -m moved; }; exit ${CLAUDE_RC:-0}\n' "$T" "$T" "$T" "$T" > "$T/clbin/claude"; chmod +x "$T/clbin/claude"
cwr() { (cd "$T" && CLAUDECODE=1 PATH="$T/clbin:$T/bin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" review "$@" --cross-vendor 2>&1); }   # the routes below are cross-vendor
cwd0() { (cd "$T" && CLAUDECODE=1 PATH="$T/clbin:$T/bin:$PATH" HOME="$T/home" python3 "$P/scripts/cw" review "$@" 2>&1); }   # no flag: the default
# 040: a Codex usage limit records no verdict, leaves the fix counter alone, names the retry time, exits non-zero and never falls back to Claude
for lim in NODE_LIMIT NODE_LIMIT_RAW; do
  seed "$T" 001 phase=review spec_verdict=none; (cd "$T" && python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;L.update('.', '001', spec_failed=['f1'])"); : > "$T/claude.log"
  o=$(export $lim=1; cwr 001); rc=$?
  [ $rc != 0 ] && echo "$o" | grep -q 'cw: Codex usage limit; retry after 4:15 PM' && [ "$(r1 spec_verdict)" = none ] && [ "$(r1 spec_failed)" = "['f1']" ] && [ "$(r1 phase)" = review ] && [ ! -s "$T/claude.log" ] && ok "$lim: usage limit records nothing, keeps spec_failed, prints the retry time, no same-vendor fallback" || bad "$lim: rc=$rc verdict=$(r1 spec_verdict) failed=$(r1 spec_failed) phase=$(r1 phase) $o"
done
(cd "$T" && python3 "$P/scripts/cw" status set 001 builder=codex >/dev/null); : > "$T/node.log"; : > "$T/claude.log"
o=$(cwr 001); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q '^CLAUDE REVIEW$' && [ ! -s "$T/node.log" ] && ok "cw review of a Codex-built ticket runs Claude, not Codex" || bad "codex-built review: rc=$rc $o $(cat "$T/node.log")"
echo "$o" | grep -q 'built by codex; reviewed by claude' && ok "cw review names the builder and the reviewer" || bad "review banner: $o"
grep -q -- '--tools Read,Grep,Glob' "$T/claude.log" && grep -q -- "--add-dir $W" "$T/claude.log" && grep -q -- '--model sonnet' "$T/claude.log" && ok "Claude review: read-only tools, worktree via --add-dir, the reviewer agent's model" || bad "claude args: $(head -1 "$T/claude.log")"
! grep -q "^pwd $W" "$T/claude.log" && grep -q 'env CLAUDECODE=unset' "$T/claude.log" && ok "Claude review runs outside the worktree (no ticket hooks) and not as a nested session" || bad "claude cwd/env: $(grep -E '^(pwd|env)' "$T/claude.log")"
grep -q '^diff --git' "$T/claude.log" && grep -q 'docs/tickets/001-demo.md' "$T/claude.log" && grep -q 'You never edit' "$T/claude.log" && ok "Claude review gets the diff, the ticket path and the reviewer rules" || bad "claude prompt: $(cat "$T/claude.log" | head -20)"
: > "$T/claude.log"; cwr 001 --adversarial "auth flow" >/dev/null
grep -q 'Adversarial focus: auth flow' "$T/claude.log" && ok "Claude review --adversarial passes the focus" || bad "claude adversarial: $(cat "$T/claude.log" | head -5)"
# 030: the headless Claude is told the spec and the final line; the driver records its verdict with --verdict
: > "$T/claude.log"; cwr 001 >/dev/null; grep -q 'docs/specs/demo.md' "$T/claude.log" && grep -q 'spec: fail: <reasons>' "$T/claude.log" && ok "Claude review prompt names the spec and the final line" || bad "claude spec prompt: $(head -12 "$T/claude.log")"
st1() { seed "$T" 001 "$@"; }
st1 phase=review spec_failed= spec_verdict= spec_reasons=; CLAUDE_SPEC='spec: pass' cwr 001 >/dev/null
[ "$(r1 spec_verdict)" = pass ] && [ "$(r1 spec_fingerprint)" = "$(wfp)" ] && ok "cw reads the headless Claude's final spec line itself and records it" || bad "claude auto pass: $(r1 spec_verdict) $(r1 spec_fingerprint)"
CLAUDE_SPEC='spec: fail: edge case missing' cwr 001 >/dev/null; [ "$(r1 spec_verdict)" = fail ] && [ "$(r1 spec_reasons)" = "edge case missing" ] && [ "$(r1 phase)" = fixing ] && ok "a Claude spec: fail line records the reasons and sets phase=fixing" || bad "claude auto fail: $(r1 spec_verdict) '$(r1 spec_reasons)' $(r1 phase)"
st1 phase=review spec_verdict=none; o=$(CLAUDE_COMMIT=$W CLAUDE_SPEC='spec: pass' cwr 001); rc=$?; git -C "$W" reset -q --hard "$H0"
[ $rc != 0 ] && echo "$o" | grep -q 'moved' && [ "$(r1 spec_verdict)" = none ] && ok "a commit while the Claude review runs records nothing" || bad "claude branch moved: rc=$rc $(r1 spec_verdict) $o"
# 030: the headless Claude is shown the diff of the tip cw captured, not the live HEAD
CT=$(git -C "$W" rev-parse HEAD); CB=$(git -C "$W" merge-base main HEAD); BR=$(git -C "$W" branch --show-current); wcommit 8; : > "$T/claude.log"
(cd "$T" && PATH="$T/clbin:$PATH" python3 - "$P/scripts/cw" "$W" "$CB" "$CT" <<'PY' >/dev/null 2>&1
import sys
from importlib.machinery import SourceFileLoader
from pathlib import Path
cw = SourceFileLoader("cwmod", sys.argv[1]).load_module()
cw.claude_review(Path(sys.argv[2]), "001", sys.argv[3], None, sys.argv[4])
PY
)
git -C "$W" checkout -q -B "$BR" "$CT"
grep -q '^diff --git' "$T/claude.log" && ! grep -q 'spec8.py' "$T/claude.log" && grep -q "git diff ${CB:0:9} ${CT:0:9}" "$T/claude.log" && ok "the Claude review reads the diff up to the captured tip, not HEAD" || bad "claude diff endpoint: $(grep -n 'spec8\|git diff' "$T/claude.log")"
# 040: a later review gets the previous findings and the diff since the last reviewed commit on the Claude path too; the first review is full
LASTF=$(git -C "$W" diff --name-only HEAD~1 HEAD); seed "$T" 001 spec_findings="old finding text" spec_tip="$(git -C "$W" rev-parse HEAD~1)"; : > "$T/claude.log"; cwr 001 >/dev/null
grep -q 'Previous review findings' "$T/claude.log" && grep -q 'old finding text' "$T/claude.log" && grep -q 'since the last reviewed commit' "$T/claude.log" && grep -q "$LASTF" "$T/claude.log" && ok "the Claude review of a later round gets the previous findings and the diff since the last reviewed commit" || bad "claude targeted: $(head -20 "$T/claude.log")"
seed "$T" 001 spec_findings= spec_tip=; : > "$T/claude.log"; cwr 001 >/dev/null; ! grep -q 'Previous review findings' "$T/claude.log" && ok "the first Claude review is a full review" || bad "claude first review not full"
[ -n "$(r1 spec_tip)" ] && ok "a recorded Claude review keeps its reviewed commit" || bad "claude spec_tip empty"
# 040: the Claude review prompt uses binary-safe patch output: a PNG shows as 'Binary files differ' and no longer crashes it
printf '\211PNG\r\n\032\n\000\000\377' > "$W/src/pic.png"; git -C "$W" add src/pic.png; git -C "$W" commit -qm png; : > "$T/claude.log"; o=$(cwr 001); rc=$?
[ $rc = 0 ] && grep -q 'Binary files' "$T/claude.log" && ok "a binary file in the diff shows as 'Binary files differ' in the Claude review prompt" || bad "claude binary diff: rc=$rc $o"
git -C "$W" reset -q --hard "$CT"
# 030: a fail verdict replaces the Spec compliance line of the open PR's body, so an old pass cannot stay live
SDR="$T/.git/coding-workflow/state"; cwr 001 >/dev/null; : > "$T/gh.log"; touch "$T/gh.created"
printf 'Summary\nA remote edit\n\nSpec compliance: pass %s\n' "$(wfp)" > "$T/gh.live"
o=$(CLAUDE_SPEC='spec: fail: edge case missing' cwr 001); rc=$?
[ $rc = 0 ] && grep -q "^gh pr edit 7 --body-file $SDR/001.pr.live.md$" "$T/gh.log" && grep -qx 'A remote edit' "$SDR/001.pr.live.md" && grep -qx 'Spec compliance: fail: edge case missing' "$SDR/001.pr.live.md" && ! grep -q 'Spec compliance: pass' "$SDR/001.pr.live.md" && ok "a fail verdict puts the fail line into the open PR's body and keeps the rest" || bad "fail line in PR: rc=$rc $o $(cat "$T/gh.log") $(cat "$SDR/001.pr.live.md" 2>&1)"
: > "$T/gh.log"; CLAUDE_SPEC='spec: pass' cwr 001 >/dev/null; ! grep -q '^gh pr edit' "$T/gh.log" && ok "a pass verdict leaves the PR body to cw pr" || bad "pass edited the PR: $(cat "$T/gh.log")"
rm -f "$T/gh.created"; : > "$T/gh.log"; o=$(CLAUDE_SPEC='spec: fail: again' cwr 001); rc=$?
[ $rc = 0 ] && ! grep -q '^gh pr edit' "$T/gh.log" && ok "a fail verdict with no open PR edits nothing" || bad "fail without PR: rc=$rc $o $(cat "$T/gh.log")"
touch "$T/gh.created" "$T/gh.viewfail"; : > "$T/gh.log"; o=$(CLAUDE_SPEC='spec: fail: again' cwr 001); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'cw pr 001' && ! grep -q '^gh pr edit' "$T/gh.log" && [ "$(r1 spec_verdict)" = fail ] && ok "a PR body that cannot be read stops cw review with the way to fix it, the verdict stays recorded" || bad "fail with unreadable PR: rc=$rc $o"
# 030: when the open PR's line cannot be updated after a fail (gh pr list, body read, body write), the fail stays recorded and cw review exits non-zero with the way to retry
for f in listfail viewfail editfail; do
  seed "$T" 001 phase=review spec_failed= spec_verdict=; touch "$T/gh.created" "$T/gh.$f"; : > "$T/gh.log"; o=$(CLAUDE_SPEC='spec: fail: again' cwr 001); rc=$?
  [ $rc != 0 ] && echo "$o" | grep -q 'cw pr 001' && echo "$o" | grep -q 'recorded' && [ "$(r1 spec_verdict)" = fail ] && [ "$(r1 phase)" = fixing ] && ok "gh $f after a fail: verdict kept, exit non-zero, retry message" || bad "gh $f: rc=$rc $(r1 spec_verdict) $(r1 phase) $o"
  rm -f "$T/gh.$f"
done
rm -f "$T/gh.created" "$T/gh.live"; : > "$T/gh.log"
# 030: there is no way to hand cw a verdict: --verdict is not an option, for either builder; nothing is recorded and nobody is called
for b in codex claude; do
  seed "$T" 001 builder=$b phase=review spec_verdict=none; : > "$T/node.log"; : > "$T/claude.log"; o=$(cwr 001 --verdict 'spec: pass'); rc=$?
  [ $rc != 0 ] && echo "$o" | grep -q 'usage' && [ "$(r1 spec_verdict)" = none ] && [ ! -s "$T/node.log" ] && [ ! -s "$T/claude.log" ] && ok "cw review --verdict is refused for a $b-built ticket: nothing recorded, nobody called" || bad "--verdict ($b): rc=$rc $(r1 spec_verdict) $o"
done
o=$(cwr 001 --bogus); [ $? != 0 ] && echo "$o" | grep -q 'usage' && ok "cw review refuses an unknown option" || bad "unknown option: $o"
(cd "$T" && python3 "$P/scripts/cw" status set 001 builder=codex >/dev/null)
CLAUDE_RC=4 cwr 001 >/dev/null; [ $? = 4 ] && ok "Claude review exits with claude's code" || bad "claude review exit code"
: > "$T/node.log"; : > "$T/claude.log"; o=$(cwd0 001); rc=$?
[ $rc = 0 ] && [ -s "$T/node.log" ] && [ ! -s "$T/claude.log" ] && echo "$o" | grep -q 'reviewed by codex (same vendor, the default)' && ok "by default a Codex-built ticket is reviewed by Codex, its own vendor" || bad "default codex-built: rc=$rc $o"
: > "$T/node.log"; : > "$T/claude.log"; o=$(cwd0 001 --same-vendor-review); rc=$?
[ $rc = 0 ] && [ -s "$T/node.log" ] && [ ! -s "$T/claude.log" ] && ok "--same-vendor-review is still accepted: it is the default" || bad "old flag: rc=$rc $o"
(cd "$T" && python3 "$P/scripts/cw" status set 001 builder=claude >/dev/null); : > "$T/node.log"; : > "$T/claude.log"
o=$(cwr 001); rc=$?
[ $rc = 0 ] && [ -s "$T/node.log" ] && [ ! -s "$T/claude.log" ] && ok "cw review --cross-vendor of a Claude-built ticket runs Codex, not Claude" || bad "claude-built review: rc=$rc $o $(cat "$T/claude.log")"
: > "$T/node.log"; : > "$T/claude.log"; st1 phase=review spec_verdict=none; o=$(CLAUDE_SPEC='spec: pass' cwd0 001); rc=$?
[ $rc = 0 ] && [ -s "$T/claude.log" ] && [ ! -s "$T/node.log" ] && echo "$o" | grep -q 'built by claude; reviewed by claude (same vendor, the default)' && [ "$(r1 spec_verdict)" = pass ] \
  && ok "by default a Claude-built ticket is reviewed by Claude and Codex is never called" || bad "default claude-built: rc=$rc $o node=$(cat "$T/node.log")"
# 030: cw status set never writes a reviewer-owned key (spec_*): only cw review does; the tests seed the state file through cwlib
seed "$T" 001 phase=review spec_verdict=none spec_fingerprint=keep
for k in spec_verdict=pass spec_fingerprint=x spec_reviewed_tip=x spec_reviewed_base=x spec_failed= spec_reasons=x spec_anything=1; do
  o=$(cd "$T" && python3 "$P/scripts/cw" status set 001 "$k" 2>&1); rc=$?
  [ $rc != 0 ] && echo "$o" | grep -q "${k%%=*}" && ok "cw status set refuses ${k%%=*}" || bad "status set ${k%%=*}: rc=$rc $o"
done
o=$(cd "$T" && python3 "$P/scripts/cw" status set 001 phase=red spec_verdict=pass 2>&1); rc=$?
[ $rc != 0 ] && [ "$(r1 phase)" = review ] && [ "$(r1 spec_verdict)" = none ] && [ "$(r1 spec_fingerprint)" = keep ] && ok "cw status set refuses the whole call when one key is reviewer-owned" || bad "status set mixed: rc=$rc $(r1 phase) $(r1 spec_verdict) $o"
(cd "$T" && python3 "$P/scripts/cw" status set 001 phase=green >/dev/null); [ "$(r1 phase)" = green ] && ok "cw status set still writes other keys" || bad "status set phase: $(r1 phase)"
# exclusions match the exact commands the build skill runs, quotes and rtk prefix included
cp "$P/templates/settings.json" "$W/.claude/settings.json"
for c in 'python3 "/p/code/0.2.0-rc1/scripts/cw" review 001' 'python3 "/p/code/0.2.0-rc1/scripts/cw" pr 001' 'rtk python3 "/p/code/0.2.0-rc1/scripts/cw" pr 001' 'rtk git push -u origin ticket/001' 'rtk gh pr create --base main'; do
  o=$(pb "$c" idX); [ -z "$o" ] && ok "not wrapped: $c" || bad "wrapped (hidden from sandbox exclusion): $c"
done
git -C "$W" checkout -q -- .claude   # the init commit tracks .claude/settings.json; restore it
# trim hook: exit line always, 30-line threshold
run_wrapped() { printf '{"cwd":"%s","tool_input":{"command":%s}}' "$W" "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")" | $H pre-bash | python3 -c 'import json,sys;print(json.load(sys.stdin)["hookSpecificOutput"]["updatedInput"]["command"])' | bash; }
o=$(run_wrapped "true"); echo "$o" | grep -q '^\[exit 0\]$' && ok "wrapped pass prints [exit 0]" || bad "no exit line on pass: $o"
o=$(run_wrapped "echo boom; exit 3"); [ $? = 0 ]; echo "$o" | grep -q '^\[exit 3\]$' && echo "$o" | grep -q boom && ok "wrapped fail prints output and [exit 3]" || bad "fail output: $o"
o=$(run_wrapped "seq 1 30"); [ "$(echo "$o" | grep -c '^[0-9]')" = 30 ] && ok "30 lines printed in full" || bad "30-line output trimmed"
o=$(run_wrapped "seq 1 31"); echo "$o" | grep -q 'full log:' && ok "31 lines trimmed with log path" || bad "31-line output not trimmed"
# cw start: model, effort, advisor, preflight (stub claude prints args and env)
mkdir -p "$T/bin"; printf '#!/bin/sh\necho "ARGS: $*"\necho "EFFORT_ENV=${CLAUDE_CODE_EFFORT_LEVEL-unset}"\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
tk() { printf '# %s: t\nBlocked by: none\nBuilder: %s\n%sEffort_PLACEHOLDER## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' "$1" "$2" "" | sed "s/Effort_PLACEHOLDER/$3/" > "$T/docs/tickets/$1-t.md"; }
tk 002 claude 'Effort: high\n'; tk 003 codex ''; tk 004 claude 'Effort: turbo\n'; tk 005 claude ''
git -C "$T" add docs/tickets; git -C "$T" commit -qm "fixture tickets"   # cw start needs the ticket on the base commit
cws() { (cd "$T" && PATH="$T/bin:$PATH" "$@" python3 "$P/scripts/cw" start $N $F 2>&1); }
N=002 F=--cross-vendor-review o=$(cws env CLAUDE_CODE_EFFORT_LEVEL=max | grep ARGS)
[ "$o" = "ARGS: --model sonnet --effort high --advisor opus /code:build 002 --cross-vendor-review" ] && ok "claude ticket: sonnet, effort high, advisor opus, flag forwarded" || bad "claude ticket args: $o"
N=002 F= o=$(cws env CLAUDE_CODE_EFFORT_LEVEL=max | grep EFFORT_ENV); [ "$o" = "EFFORT_ENV=unset" ] && ok "CLAUDE_CODE_EFFORT_LEVEL removed from child env" || bad "effort env leaked: $o"
N=003 F= o=$(cws env | grep ARGS); [ "$o" = "ARGS: --model sonnet --effort medium /code:build 003" ] && ok "codex ticket: no advisor, default effort medium" || bad "codex ticket args: $o"
N=004 F= cws env >/dev/null; [ $? -ne 0 ] && ok "Effort: turbo rejected" || bad "Effort: turbo accepted"
N=005 F= o=$(cws env DISABLE_TELEMETRY=1); echo "$o" | grep -q DISABLE_TELEMETRY && ok "preflight names DISABLE_TELEMETRY" || bad "preflight: $o"
N=003 F= o=$(cws env DISABLE_TELEMETRY=1 | grep ARGS); [ -n "$o" ] && ok "preflight skipped for codex ticket" || bad "codex ticket blocked by preflight"
python3 - "$T" <<'PY' && ok "state records advisor and effort" || bad "state fields"
import json, subprocess, sys
d = subprocess.check_output(["git", "-C", sys.argv[1], "rev-parse", "--path-format=absolute", "--git-common-dir"], text=True).strip()
a = json.load(open(d + "/coding-workflow/state/002.json")); c = json.load(open(d + "/coding-workflow/state/003.json"))
assert (a["advisor"], a["effort"], a["advisor_calls"], a["transcripts"]) == ("opus", "high", 0, []), a
assert (c["advisor"], c["effort"]) == (None, "medium"), c
PY
# advisor counter on a fixture built from the sample in docs/spikes.md
python3 - "$P" <<'PY' && ok "advisor counter counts calls only, once each" || bad "advisor counter"
import json, re, sys, tempfile
sys.path.insert(0, sys.argv[1] + "/scripts")
import cwlib as L
sample = re.search(r"```jsonl\n(.*?)```", open(sys.argv[1] + "/docs/spikes.md").read(), re.S).group(1).strip().splitlines()
call = sample[0]
other = json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash", "id": "x"}]}})
decl = json.dumps({"type": "api-request-blob", "shape": {"tools": [{"type": "advisor_20260301", "name": "advisor"}]}})
ref = json.dumps({"type": "api-request-blob", "x": {"type": "tool_addition", "tool": {"type": "tool_reference", "name": "advisor"}}})
f = tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False)
f.write("\n".join([decl, ref, call, other, call, call.replace("srvtoolu_01S7M36bp48FZVBF6d1HVNJG", "srvtoolu_second")]) + "\n"); f.close()
assert L.advisor_calls(f.name) == 2, L.advisor_calls(f.name)   # duplicate line of the same call counts once
assert L.advisor_calls("/nonexistent") == 0 and L.advisor_calls(None) == 0
PY
# post-edit hook records transcripts
stj() { python3 -c "import json,subprocess;d=subprocess.check_output(['git','-C','$T','rev-parse','--path-format=absolute','--git-common-dir'],text=True).strip();print(json.dumps(json.load(open(d+'/coding-workflow/state/$1.json')).get('$2')))"; }
pe() { printf '{"cwd":"%s","transcript_path":"%s","tool_input":{"file_path":"%s"}}' "$1" "$2" "$1/src/a.py" | $H post-edit >/dev/null 2>&1; }
pe "$W" /tmp/t.jsonl
[ "$(stj 001 transcripts)" = '["/tmp/t.jsonl"]' ] && ok "post-edit records transcripts" || bad "transcripts not recorded: $(stj 001 transcripts)"
# watch column and status line
(cd "$T" && python3 "$P/scripts/cw" status set 002 phase=review) >/dev/null
o=$(cd "$T" && python3 "$P/scripts/cw" status show); echo "$o" | grep -q ' adv ' && echo "$o" | grep -E '^ 002 ' | grep -q 'NO ADVISOR CALLS' && ok "watch flags claude ticket in review with 0 advisor calls" || bad "watch advisor flag: $o"
echo "$o" | grep -E '^ 003 ' | grep -qv 'NO ADVISOR CALLS' && ok "watch does not flag codex ticket" || bad "codex ticket flagged"
o=$(echo "{\"cwd\":\"$T/.worktrees/ticket-002\"}" | python3 "$P/scripts/cw" status line); [ "$o" = "002 · review · check - · adv 0" ] && ok "status line shows adv N" || bad "status line: $o"
o=$(echo "{\"cwd\":\"$T/.worktrees/ticket-003\"}" | python3 "$P/scripts/cw" status line); echo "$o" | grep -q adv && bad "status line shows adv for codex ticket" || ok "status line omits adv for codex ticket"
# advisor count across sessions
python3 - "$T" <<'PY'
import json, sys
def call(i): return json.dumps({"message": {"content": [{"type": "server_tool_use", "name": "advisor", "id": i}]}})
open(sys.argv[1] + "/tr1.jsonl", "w").write(call("a1") + "\n" + call("a2") + "\n")
open(sys.argv[1] + "/tr2.jsonl", "w").write(call("b1") + "\n")
open(sys.argv[1] + "/tr3.jsonl", "w").write(json.dumps({"message": {"content": []}}) + "\n")
PY
W2="$T/.worktrees/ticket-002"
pe "$W2" "$T/tr1.jsonl"; pe "$W2" "$T/tr2.jsonl"; pe "$W2" "$T/tr1.jsonl"
[ "$(stj 002 transcripts)" = "[\"$T/tr1.jsonl\", \"$T/tr2.jsonl\"]" ] && ok "transcripts keeps both paths once, in order" || bad "transcripts: $(stj 002 transcripts)"
o=$(echo "{\"cwd\":\"$W2\"}" | python3 "$P/scripts/cw" status line); [ "$o" = "002 · review · check - · adv 3" ] && ok "status line sums advisor calls over transcripts (2+1)" || bad "status line sum: $o"
pe "$W2" "$T/tr3.jsonl"
o=$(cd "$T" && python3 "$P/scripts/cw" status show); echo "$o" | grep -E '^ 002 ' | grep -q 'NO ADVISOR CALLS' && bad "watch flags ticket whose earlier transcript had calls: $o" || ok "watch does not flag when only the latest transcript has none"
[ "$(st 002 advisor_calls)" = 3 ] && ok "watch stores the summed advisor_calls" || bad "advisor_calls: $(st 002 advisor_calls)"
sd=$(git -C "$T" rev-parse --path-format=absolute --git-common-dir)/coding-workflow/state
printf '{"ticket":"004","advisor":"opus","phase":"review","transcript_path":"%s"}' "$T/tr1.jsonl" > "$sd/004.json"
o=$(cd "$T" && python3 "$P/scripts/cw" status show); [ "$(st 004 advisor_calls)" = 2 ] && echo "$o" | grep -E '^ 004 ' | grep -qv 'NO ADVISOR CALLS' && ok "old state with transcript_path is still counted" || bad "legacy state: $o"
rm "$sd/004.json"
# usage per ticket: fixture transcripts with known counts
python3 - "$T" <<'PY'
import json, sys
def msg(i, a, b, c, d):
    return json.dumps({"type": "assistant", "message": {"id": i, "usage": {"input_tokens": a, "output_tokens": b, "cache_creation_input_tokens": c, "cache_read_input_tokens": d}}})
open(sys.argv[1] + "/u1.jsonl", "w").write("\n".join([msg("m1", 1, 2, 3, 4), msg("m1", 1, 2, 3, 4), msg("m2", 100, 200, 300, 400_000)]) + '\n{"type":"assistant","message":{"id":"m3","usa')
open(sys.argv[1] + "/u1copy.jsonl", "wb").write(open(sys.argv[1] + "/u1.jsonl", "rb").read() + b'\xe2\x82')
open(sys.argv[1] + "/u2.jsonl", "w").write(msg("m4", 5, 5, 5, 5) + "\n")
PY
python3 - "$P" "$T" <<'PY' && ok "usage counts four fields once per message id, skips bad lines and files" || bad "usage counter"
import sys
sys.path.insert(0, sys.argv[1] + "/scripts")
import cwlib as L
T = sys.argv[2]
assert L.usage_total({"transcripts": [T + "/u1.jsonl"]}) == {"input": 101, "output": 202, "cache_write": 303, "cache_read": 400_004}
assert L.usage_total({"transcripts": ["/nonexistent"]}) is None and L.usage_total({}) is None
assert L.usage_total({"transcripts": [T + "/u1.jsonl", T + "/u1copy.jsonl"]})["input"] == 101   # a forked copy counts once
assert L.usage_total({"transcripts": [T + "/u1.jsonl", T + "/u2.jsonl", "/nonexistent"]})["input"] == 106
assert L.usage_total({"transcript_path": T + "/u2.jsonl"})["output"] == 5
assert [L.tok(n) for n in (0, 999, 1000, 340_000, 1_234_567)] == ["0", "999", "1.0k", "340k", "1.2M"], [L.tok(n) for n in (0, 999, 1000, 340_000, 1_234_567)]
PY
W5="$T/.worktrees/ticket-002"
pe "$W5" "$T/u1.jsonl"; pe "$W5" "$T/u2.jsonl"
o=$(cd "$T" && python3 "$P/scripts/cw" watch --once); echo "$o" | grep -q ' tok ' && echo "$o" | grep -E '^ 002 ' | grep -q ' 400k ' && ok "status shows the usage column (sum 400k)" || bad "usage column: $o"
printf '{"ticket":"005","phase":"red","transcripts":["/nonexistent"]}' > "$sd/005.json"
o=$(cd "$T" && python3 "$P/scripts/cw" status show); echo "$o" | grep -E '^ 005 ' | grep -qE 'stalled +- +- +- +- ' && ok "status shows - for a ticket without transcript" || bad "usage dash: $o"
[ "$(st 002 usage)" = "{'input': 106, 'output': 207, 'cache_write': 308, 'cache_read': 400009}" ] && ok "usage stored in state" || bad "usage state: $(st 002 usage)"
rm "$sd/005.json"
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
# 009: GitHub issues per ticket, docs PR, cw next (stub gh keeps its state in $GH)
GH=$T/ghs; mkdir -p "$GH" "$T/ghbin"
cat > "$T/ghbin/gh" <<'PY'
#!/usr/bin/env python3
import json, os, sys
D = os.environ["GHSTUB"]; a = sys.argv[1:]
open(D + "/log", "a").write(" ".join(a) + "\n")
def rd(n, d):
    try: return json.load(open(f"{D}/{n}"))
    except OSError: return d
def wr(n, v): json.dump(v, open(f"{D}/{n}", "w"))
def opt(k, all=False):
    v = [a[i + 1] for i, x in enumerate(a) if x == k and i + 1 < len(a)]
    return v if all else (v[0] if v else None)
if a[:2] == ["auth", "status"]:
    m = os.environ.get("GHAUTH", "ok")
    if m == "no": sys.exit("You are not logged into any GitHub hosts")
    print("Logged in to github.com account t (keyring)" if m == "keyring" else "Logged in to github.com account t (/h/.config/gh/hosts.yml)")
elif a[:2] == ["label", "list"]: print(json.dumps([{"name": n} for n in rd("labels", [])]))
elif a[:2] == ["label", "create"]: wr("labels", rd("labels", []) + [a[2]])
elif a[:2] == ["issue", "create"]:
    i = rd("issues", {}); n = len(i) + 1
    i[str(n)] = {"title": opt("--title"), "body": sys.stdin.read(), "labels": opt("--label", True)}; wr("issues", i)
    print(f"https://github.com/o/r/issues/{n}")
elif a[:2] == ["issue", "view"]: print(json.dumps({k: rd("issues", {})[a[2]].get(k, "OPEN") for k in (opt("--json") or "title,body").split(",")}))
elif a[:2] == ["issue", "close"]:
    i = rd("issues", {}); i[a[2]]["state"] = "CLOSED"; wr("issues", i)
elif a[:2] == ["issue", "edit"] and os.environ.get("GHEDITFAIL"): sys.exit(1)
elif a[:2] == ["issue", "edit"]:
    i = rd("issues", {})
    if opt("--title"): i[a[2]]["title"] = opt("--title")
    if "--body-file" in a: i[a[2]]["body"] = sys.stdin.read()
    wr("issues", i)
elif a[:2] == ["pr", "list"] and os.environ.get("GHPRFAIL"): sys.exit(1)
elif a[:2] == ["pr", "list"]:
    h, st = opt("--head"), opt("--state") or "open"
    print(json.dumps([p for p in rd("prs", []) if (not h or p["headRefName"] == h)
                      and (st == "all" or p["state"] == st.upper())][:int(opt("--limit") or 99)]))
elif a[:2] == ["pr", "create"]:
    p = rd("prs", []); n = 50 + len(p)
    p.append({"number": n, "state": "OPEN", "headRefName": opt("--head"), "title": opt("--title"), "body": opt("--body")}); wr("prs", p)
    print(f"https://github.com/o/r/pull/{n}")
else: sys.exit(1)
PY
chmod +x "$T/ghbin/gh"
mkr() { # dir: fixture repo with a bare remote; tickets 001 (Effort high) and 002 (no Effort, blocked by 001)
  rm -rf "$1" "$1.git"; git init -q --bare "$1.git"; git init -q -b main "$1"; git -C "$1" config user.email t@t; git -C "$1" config user.name t
  git -C "$1" remote add origin "$1.git"; mkdir -p "$1/docs/tickets"
  printf '# 001: alpha\nBlocked by: none\nBuilder: claude\nEffort: high\n## Data shape\nx\n## Delivers\nx\n## May edit\n- a\n## Must not touch\nx\n## Check\nx\n' > "$1/docs/tickets/001-alpha.md"
  printf '# 002: beta\nBlocked by: #001\nBuilder: codex\n## Data shape\nx\n## Delivers\nx\n## May edit\n- b\n## Must not touch\nx\n## Check\nx\n' > "$1/docs/tickets/002-beta.md"
  git -C "$1" add -A; git -C "$1" commit -qm init; }
cwx() { (cd "$R" && PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" "$@" 2>&1); }
cnt() { grep -c "^$1" "$GH/log" 2>/dev/null; true; }
ghj() { python3 -c "import json;d=json.load(open('$GH/$1'));print($2)"; }
R=$T/r9; mkr "$R"
o=$(GHAUTH=no cwx issues); [ $? -ne 0 ] && echo "$o" | grep -q -- '--insecure-storage' && [ "$(cnt 'issue create')" = 0 ] && ok "cw issues without gh auth names the fix, creates nothing" || bad "issues no-auth: $o"
o=$(cwx issues); [ "$(echo "$o" | wc -l)" = 2 ] && ok "cw issues prints one line per ticket" || bad "issues output: $o"
[ "$(cnt 'issue create')" = 2 ] && ok "cw issues creates two issues" || bad "issue creates: $(cnt 'issue create')"
[ "$(ghj issues "d['1']['title']")" = "001: alpha" ] && ok "issue title is 'NNN: title'" || bad "issue title: $(ghj issues "d['1']['title']")"
[ "$(ghj issues "sorted(d['2']['labels'])")" = "['builder:codex', 'ticket']" ] && ok "issue labels: ticket and builder:<x>" || bad "labels: $(ghj issues "d['2']['labels']")"
[ "$(ghj labels 'sorted(d)')" = "['builder:claude', 'builder:codex', 'ticket']" ] && ok "missing labels created once" || bad "labels: $(ghj labels 'd')"
[ "$(ghj issues "d['1']['body'].splitlines()[0]")" = "Source of truth: docs/tickets/001-alpha.md on main. Edit the file, not this issue." ] && ok "issue body starts with source-of-truth line" || bad "issue body head"
grep -A1 '^Effort:' "$R/docs/tickets/001-alpha.md" | grep -qx 'Issue: #1' && ok "Issue: line written under Effort:" || bad "no Issue line under Effort"
grep -A1 '^Builder:' "$R/docs/tickets/002-beta.md" | grep -qx 'Issue: #2' && ok "Issue: line written under Builder: when no Effort" || bad "no Issue line under Builder"
python3 "$P/scripts/lint-tickets.py" "$R/docs/tickets" && ok "lint accepts tickets with Issue lines" || bad "lint rejects Issue line"
: > "$GH/log"; cwx issues >/dev/null
[ "$(cnt 'issue create')" = 0 ] && [ "$(cnt 'issue edit')" = 0 ] && ok "cw issues second run changes nothing" || bad "second run not idempotent: $(cat "$GH/log")"
sed -i 's/^x$/changed/' "$R/docs/tickets/001-alpha.md"; : > "$GH/log"; cwx issues >/dev/null
[ "$(cnt 'issue create')" = 0 ] && [ "$(cnt 'issue edit')" = 1 ] && ok "changed ticket triggers one body update" || bad "edit count: $(cat "$GH/log")"
# 023: merged tickets get no issue; a renamed ticket's issue title is edited once
R9=$R; GH9=$GH; R=$T/r23; GH=$T/ghs23; mkdir -p "$GH"; mkr "$R"; cwx issues >/dev/null
mkt() { printf '# %s: %s\nBlocked by: none\nBuilder: claude\n## Data shape\nx\n' "$1" "$2" > "$R/docs/tickets/$1-$2.md"; }
mkt 003 gamma; mkt 004 delta
echo '[{"number":60,"state":"MERGED","headRefName":"ticket/003"},{"number":61,"state":"MERGED","headRefName":"ticket/002"}]' > "$GH/prs"
mkdir -p "$R/.git/coding-workflow/state"; echo '{"phase":"merged"}' > "$R/.git/coding-workflow/state/004.json"
sed -i '1s/alpha/alpha2/' "$R/docs/tickets/001-alpha.md"; sed -i '1s/beta/beta2/' "$R/docs/tickets/002-beta.md"
: > "$GH/log"; o=$(cwx issues)
echo "$o" | grep -q '^003: skipped (merged)' && echo "$o" | grep -q '^004: skipped (merged)' && [ "$(cnt 'issue create')" = 0 ] && ok "cw issues skips merged tickets (PR and state file), no issue created" || bad "merged skip: $o"
echo "$o" | grep -q '^001: retitled #1' && echo "$o" | grep -q '^002: retitled #2' && [ "$(ghj issues "d['1']['title']")" = "001: alpha2" ] && ok "renamed ticket (merged or not) gets its issue title edited" || bad "retitle: $o"
: > "$GH/log"; o=$(cwx issues)
echo "$o" | grep -qE 'created|retitled' && bad "second run changed things: $o" || ok "cw issues rerun prints no created or retitled"
[ "$(cnt 'issue edit')" = 0 ] && [ "$(cnt 'issue create')" = 0 ] || bad "rerun wrote: $(cat "$GH/log")"
mkt 005 eps; o=$(GHPRFAIL=1 cwx issues); echo "$o" | grep -q '^005: created' && ok "failed PR lookup counts as not merged, no crash" || bad "pr lookup failure: $o"
mkt 006 zeta; echo '[{"number":70,"state":"MERGED","headRefName":"ticket/006"},{"number":71,"state":"CLOSED","headRefName":"ticket/006"}]' > "$GH/prs"
o=$(cwx issues); echo "$o" | grep -q '^006: skipped (merged)' && ok "older merged PR still counts when a newer PR is closed" || bad "merged then closed: $o"
sed -i '1s/alpha2/alpha3/' "$R/docs/tickets/001-alpha.md"; o=$(GHEDITFAIL=1 cwx issues)
echo "$o" | grep -q '^001: #1 edit failed' && ok "rejected title edit is not reported as retitled" || bad "edit failure: $o"
# a PR merged by GitHub's bot (auto-merge) does not close its "Closes #N" issue: cw issues closes it, once
sed -i '1s/alpha3/alpha2/' "$R/docs/tickets/001-alpha.md"; echo '[{"number":62,"state":"MERGED","headRefName":"ticket/001"}]' > "$GH/prs"; : > "$GH/log"
o=$(cwx issues); echo "$o" | grep -q '^001: closed #1 (merged)' && [ "$(ghj issues "d['1'].get('state')")" = CLOSED ] && [ "$(ghj issues "d['4'].get('state', 'OPEN')")" = OPEN ] && ok "cw issues closes the open issue of a merged ticket, and leaves an unmerged ticket's issue open" || bad "close merged: $o"
: > "$GH/log"; o=$(cwx issues); [ "$(cnt 'issue close')" = 0 ] && ok "cw issues does not close an issue twice" || bad "closed twice: $(cat "$GH/log")"
R=$R9; GH=$GH9
git -C "$R" add -A; git -C "$R" commit -qm issues; git -C "$R" checkout -q -b tickets/x
cwx pr --docs tickets/x >/dev/null; cwx pr --docs tickets/x >/dev/null
[ "$(ghj prs 'len(d)')" = 1 ] && ok "cw pr --docs opens one PR, idempotent" || bad "docs PRs: $(ghj prs 'len(d)')"
[ "$(ghj prs "d[0]['title']")" = "Spec and tickets: x" ] && ghj prs "d[0]['body']" | grep -q '#1' && ghj prs "d[0]['body']" | grep -q '#2' && ok "docs PR title and issue links" || bad "docs PR: $(ghj prs 'd[0]')"
git -C "$R" ls-remote origin tickets/x | grep -q tickets/x && ok "cw pr --docs pushes the branch" || bad "branch not pushed"
cwx pr --docs tickets/other | grep -qi 'branch' && ok "cw pr --docs refuses a branch that is not checked out" || bad "wrong branch accepted"
nx() { cwx next; }
R=$T/n9; mkr "$R"; git -C "$R" rm -rq docs/tickets; git -C "$R" commit -qm none; echo '[]' > "$GH/prs"
o=$(nx); echo "$o" | grep -q '/code:grill-with-docs' && echo "$o" | grep -q '/code:to-spec' && ok "next: no spec" || bad "next no spec: $o"
mkdir -p "$R/docs/specs"; echo s > "$R/docs/specs/f.md"
o=$(nx); echo "$o" | grep -q '/code:tickets' && ok "next: spec without tickets" || bad "next spec only: $o"
git -C "$R" checkout -q HEAD~1 -- docs/tickets; git -C "$R" reset -q
echo '[{"number":5,"state":"OPEN","headRefName":"tickets/f"}]' > "$GH/prs"
o=$(nx); echo "$o" | grep -qi 'merge the spec and tickets PR' && ok "next: docs PR open" || bad "next docs PR: $o"
echo '[{"number":5,"state":"MERGED","headRefName":"tickets/f"}]' > "$GH/prs"
o=$(nx); echo "$o" | grep -q 'cw start 001' && ! echo "$o" | grep -q 'cw start 002' && ok "next: unblocked ticket without worktree" || bad "next start: $o"
echo '[{"number":7,"state":"OPEN","headRefName":"ticket/001"}]' > "$GH/prs"; mkdir -p "$R/.worktrees/ticket-001"
o=$(nx); echo "$o" | grep -q 'review and merge PR #7' && ok "next: ticket PR open" || bad "next review: $o"
echo '[{"number":7,"state":"MERGED","headRefName":"ticket/001"},{"number":8,"state":"MERGED","headRefName":"ticket/002"}]' > "$GH/prs"; mkdir -p "$R/.worktrees/ticket-002"
o=$(nx); echo "$o" | grep -q 'cw clean' && ok "next: merged tickets with worktrees" || bad "next clean: $o"
rm -r "$R/.worktrees"
o=$(nx); echo "$o" | grep -q '/code:retro' && ok "next: everything merged" || bad "next retro: $o"
o=$(cwx status show | tail -1); echo "$o" | grep -q '/code:retro' && ok "watch ends with the next step" || bad "watch last line: $o"
mkdir -p "$T/l9"; cp "$R/docs/tickets/001-alpha.md" "$T/l9/"
sed -i 's/^Effort: high$/Effort: high\nIssue: #4/' "$T/l9/001-alpha.md"; python3 "$P/scripts/lint-tickets.py" "$T/l9" >/dev/null && ok "lint accepts Issue: #4" || bad "lint rejects Issue: #4"
sed -i 's/^Issue: #4$/Issue: 4x/' "$T/l9/001-alpha.md"; python3 "$P/scripts/lint-tickets.py" "$T/l9" >/dev/null && bad "lint accepts Issue: 4x" || ok "lint rejects Issue: 4x"
# 010: package name, CI, standalone ticket lint
fx() { d="$T/$1"; mkdir -p "$d"; (cd "$d" && git init -q -b main . && python3 "$P/scripts/setup.py" "${@:2}" >/dev/null); }
fx pk textstats
[ -d "$T/pk/src/textstats" ] && [ -d "$T/pk/tests/textstats" ] && grep -q '^name = "textstats"' "$T/pk/pyproject.toml" && ok "setup uses the package argument" || bad "setup package argument"
fx cw-dogfood-2
[ -d "$T/cw-dogfood-2/src/cw_dogfood_2" ] && grep -q '^name = "cw_dogfood_2"' "$T/cw-dogfood-2/pyproject.toml" && ok "setup defaults package to the folder name" || bad "setup default package"
[ -f "$T/pk/.github/workflows/check.yml" ] && grep -q 'pull_request' "$T/pk/.github/workflows/check.yml" && grep -q 'astral-sh/setup-uv' "$T/pk/.github/workflows/check.yml" && grep -q './check full' "$T/pk/.github/workflows/check.yml" && ok "setup adds the CI workflow" || bad "setup CI workflow"
[ -f "$T/pk/.code/lint-tickets.py" ] && ok "setup adds .code/lint-tickets.py" || bad "setup .code/lint-tickets.py"
python3 -c "import tomllib,sys;sys.exit('.code' not in tomllib.load(open('$T/pk/pyproject.toml','rb'))['tool']['ruff'].get('extend-exclude',[]))" && ok "ruff skips the plugin's .code/" || bad "pyproject: ruff lints .code/ (new ruff default rules fail it)"
python3 -c "import tomllib,sys;sys.exit(not tomllib.load(open('$T/pk/pyproject.toml','rb'))['tool']['ruff']['lint'].get('select'))" 2>/dev/null && ok "skeleton pins ruff lint select" || bad "pyproject: no tool.ruff.lint.select (ruff default rules drift per release)"
mkdir -p "$T/pk/docs/tickets"; sed 's/^Builder: claude$/Builder: claude\nEffort: hgih/' docs/tickets/001-demo.md > "$T/pk/docs/tickets/001-demo.md"
o=$(cd "$T/pk" && ./check full 2>&1); rc=$?; [ $rc -ne 0 ] && echo "$o" | grep -q hgih && ok "./check full fails on a bad Effort" || bad "check full bad Effort (rc=$rc): $o"
o=$(cd "$T" && python3 -I "$T/pk/.code/lint-tickets.py" "$T/pk/docs/tickets" 2>&1); echo "$o" | grep -q hgih && ok "standalone lint runs with no plugin" || bad "standalone lint: $o"
a=$(python3 -c "import re,sys;print(re.search(r'^EFFORTS = (\\(.*?\\))',open('$P/scripts/lint-tickets.py').read(),re.M).group(1))")
b=$(python3 -c "import sys;sys.path.insert(0,'$P/scripts');from cwlib import EFFORTS;print(repr(EFFORTS))")
[ "$(python3 -c "print(tuple($a)==$b)")" = True ] && ok "lint EFFORTS equals cwlib.EFFORTS" || bad "EFFORTS differ: $a vs $b"
b1=$(cd "$T/pk" && find . -path ./.git -prune -o -type f -print | sort | md5sum); (cd "$T/pk" && python3 "$P/scripts/setup.py" textstats >/dev/null)
[ "$b1" = "$(cd "$T/pk" && find . -path ./.git -prune -o -type f -print | sort | md5sum)" ] && ok "setup rerun with package is a no-op" || bad "setup rerun with package changed files"
# 012: canonical cw call, honest exit codes
mv "$W/.claude/settings.json" "$T/settings.bak"   # no exclusions: only the canonical rule may skip the wrapper
CANON='python3 "'$P'/scripts/cw" review 011'
for c in 'CW=x; python3 "$CW" review 011' 'git commit -m a && python3 "/p/scripts/cw" pr 011' 'cd x && python3 "/p/scripts/cw" issues'; do
  o=$(pb "$c" idX 2>&1); rc=$?
  want='python3 "'$P'/scripts/cw" '$(echo "$c" | sed -E 's/.*"[^"]*cw" |.*"\$CW" //')
  [ $rc = 2 ] && echo "$o" | grep -qF "$want" && ok "pre-bash blocks non-canonical cw call, names: $want" || bad "non-canonical cw call (rc=$rc want '$want'): $c -> $o"
done
for c in 'python3 "/p/scripts/cw" review 011' 'rtk python3 "/p/scripts/cw" review 011' 'python3 "/p/scripts/cw" pr 011' 'python3 "/p/scripts/cw" issues'; do
  o=$(pb "$c" idX 2>&1); rc=$?
  [ $rc = 0 ] && [ -z "$o" ] && ok "canonical cw call passes unwrapped: $c" || bad "canonical cw call (rc=$rc): $c -> $o"
done
expect "pre-bash blocks non-canonical cw call in the main checkout too" 2 pm 'cd x && python3 "/p/scripts/cw" pr 011'
expect "pre-bash allows echo that mentions cw review" 0 pb 'echo python3 "/p/scripts/cw" review 011' idX
# a | inside quotes is a grep pattern, not a pipe: BRE \|, ERE | and single quotes
expect "pre-bash allows grep BRE alternation naming cw issues" 0 pb 'grep -n "excludedCommands\|cw issues\|cw review" tests/smoke.sh' idX
expect "pre-bash allows grep ERE alternation naming cw review" 0 pb 'grep -nE "x|cw review" f' idX
expect "pre-bash allows single-quoted alternation naming cw pr" 0 pb "grep -n 'x|cw pr 1' f" idX
expect "pre-bash allows grep alternation naming cw restack" 0 pb 'grep -n "x\|cw restack 2" f' idX
expect "pre-bash still blocks a real pipe into cw issues" 2 pb 'true | python3 "/p/scripts/cw" issues' idX
expect "pre-bash allows cw start (not a call it polices)" 0 pb 'python3 "/p/scripts/cw" status set 001 phase=red' idX
mv "$T/settings.bak" "$W/.claude/settings.json"
o=$(pb 'pytest -q | tail -5' idX 2>&1); rc=$?
[ $rc = 2 ] && echo "$o" | grep -qF "Output is already trimmed and the exit code reported; run it without the pipe." && ok "pre-bash blocks | tail in a ticket worktree" || bad "pipe into tail (rc=$rc): $o"
expect "pre-bash blocks | head" 2 pb 'git log 2>&1 | head -n 3' idX
expect "pre-bash blocks | rtk tail" 2 pb 'pytest -q | rtk tail -5' idX
expect "pre-bash passes plain pytest -q" 0 pb 'pytest -q' idX
expect "pre-bash passes a pipe that does not end in tail or head" 0 pb 'head -c 5 big.txt | tr a b' idX
expect "main checkout allows | tail" 0 pm 'pytest -q | tail -5'
# 014: cw doctor and cw next compare the running plugin version with the newest installed one
for v in 0.2.0-rc5 0.2.0-rc10; do
  mkdir -p "$T/dc/$v/scripts" "$T/dc/$v/.claude-plugin"; cp -r "$P/scripts/cw" "$P/scripts/cwlib.py" "$P/scripts/providers" "$T/dc/$v/scripts/"; echo "{\"version\":\"$v\"}" > "$T/dc/$v/.claude-plugin/plugin.json"
done
cwv() { (cd "$T/r9" && CW_PLUGIN_CACHE="$T/dc" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$T/dc/$1/scripts/cw" "${@:2}" 2>&1); }
o=$(cwv 0.2.0-rc5 doctor); rc=$?
[ $rc -ne 0 ] && echo "$o" | grep -q '^FAIL.*version.*0.2.0-rc10' && ok "cw doctor fails the version line when cw is older than the newest installed" || bad "doctor old (rc=$rc): $o"
o=$(cwv 0.2.0-rc10 doctor)
echo "$o" | grep -q '^ok .*version' && ok "cw doctor passes the version line from the newest version" || bad "doctor newest: $o"
echo "$o" | grep -qi 'shim' && echo "$o" | grep -qi 'codex' && echo "$o" | grep -q 'gh auth' && echo "$o" | grep -qi 'branch protection' && ok "cw doctor prints the shim, codex, gh and branch protection lines" || bad "doctor lines: $o"
mkdir -p "$T/dc2/0.2.0/scripts" "$T/dc2/0.2.0/.claude-plugin"; cp -r "$P/scripts/cw" "$P/scripts/cwlib.py" "$P/scripts/providers" "$T/dc2/0.2.0/scripts/"; echo '{"version":"0.2.0"}' > "$T/dc2/0.2.0/.claude-plugin/plugin.json"
o=$(cd "$T/r9" && CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$T/dc2/0.2.0/scripts/cw" doctor 2>&1)
echo "$o" | grep -q '^FAIL.*version.*none' && ok "cw doctor fails the version line when no version is installed" || bad "doctor empty cache: $o"
cwv 0.2.0-rc5 next | grep -q 'cw doctor' && ok "cw next says to run cw doctor when cw is older" || bad "next old: $(cwv 0.2.0-rc5 next)"
cwv 0.2.0-rc10 next | grep -q 'cw doctor' && bad "cw next mentions cw doctor from the newest version" || ok "cw next stays quiet from the newest version"
# 012: cw start takes a fresh base
sf() { # dir: clone + bare origin; tickets 001 and 003 (blocked by #002) on main
  rm -rf "$1" "$1.git" "$1.o"; git init -q --bare -b main "$1.git"; git init -q -b main "$1"
  git -C "$1" config user.email t@t; git -C "$1" config user.name t; git -C "$1" remote add origin "$1.git"; mkdir -p "$1/docs/tickets"
  for n in 001 003; do printf '# %s: s\nBlocked by: %s\nBuilder: codex\n## Data shape\nx\n## Delivers\nx\n## May edit\n- a\n## Must not touch\nx\n## Check\nx\n' "$n" "$([ $n = 003 ] && echo '#002' || echo none)" > "$1/docs/tickets/$n-s.md"; done
  git -C "$1" add -A; git -C "$1" commit -qm init; git -C "$1" push -q origin main
  git clone -q "$1.git" "$1.o"; git -C "$1.o" config user.email t@t; git -C "$1.o" config user.name t; }
sc() { (cd "$1" && PATH="$T/ghbin:$T/bin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" start "$2" 2>&1); }   # stub claude first on PATH
echo '[]' > "$GH/prs"
R=$T/s1; sf "$R"; mkdir -p "$R.o/docs/tickets"
printf '# 002: late\nBlocked by: none\nBuilder: codex\n## Data shape\nx\n## Delivers\nx\n## May edit\n- a\n## Must not touch\nx\n## Check\nx\n' > "$R.o/docs/tickets/002-late.md"
git -C "$R.o" add -A; git -C "$R.o" commit -qm "late ticket"; git -C "$R.o" push -q origin main
o=$(sc "$R" 002); rc=$?; tip=$(git --git-dir="$R.git" rev-parse main)
[ $rc = 0 ] && [ "$(git -C "$R" rev-parse ticket/002)" = "$tip" ] && ok "cw start bases the worktree on origin/main when local main is behind" || bad "fresh base (rc=$rc tip=$tip got=$(git -C "$R" rev-parse ticket/002 2>&1)): $o"
[ "$(git -C "$R" rev-parse main)" = "$tip" ] && ok "cw start fast-forwards local main" || bad "local main not fast-forwarded"
R=$T/s2; sf "$R"; git -C "$R.o" commit -q --allow-empty -m remote; git -C "$R.o" push -q origin main; git -C "$R" commit -q --allow-empty -m local
o=$(sc "$R" 001); rc=$?
[ $rc -ne 0 ] && echo "$o" | grep -qi 'diverged' && [ ! -d "$R/.worktrees/ticket-001" ] && ok "cw start refuses when local main diverged" || bad "diverged main (rc=$rc): $o"
R=$T/s3; sf "$R"; printf '# 009: loose\nBlocked by: none\nBuilder: codex\n## Data shape\nx\n## Delivers\nx\n## May edit\n- a\n## Must not touch\nx\n## Check\nx\n' > "$R/docs/tickets/009-loose.md"
o=$(sc "$R" 009); rc=$?
[ $rc -ne 0 ] && echo "$o" | grep -q 'docs/tickets/009-' && echo "$o" | grep -q 'main' && [ ! -d "$R/.worktrees/ticket-009" ] && ok "cw start refuses a ticket missing on the base, naming base and file" || bad "missing ticket (rc=$rc): $o"
R=$T/s4; sf "$R"; git -C "$R.o" switch -q -c ticket/002; git -C "$R.o" commit -q --allow-empty -m blocker; git -C "$R.o" push -q origin ticket/002
o=$(sc "$R" 003); rc=$?
[ $rc = 0 ] && [ "$(git -C "$R" rev-parse ticket/003)" = "$(git --git-dir="$R.git" rev-parse ticket/002)" ] && ok "stacked ticket bases on origin/ticket/<blocker>" || bad "stacked base (rc=$rc): $o"
# 015: a stacked ticket exists only on origin/main; ticket/001 was cut before it landed
R=$T/s5; sf "$R"
git -C "$R.o" switch -qc ticket/001; git -C "$R.o" commit -q --allow-empty -m blocker; git -C "$R.o" push -q "$R" ticket/001; git -C "$R.o" switch -q main
printf '# 002: late stack\nBlocked by: #001\nBuilder: codex\n## Data shape\nx\n## Delivers\nx\n## May edit\n- a\n## Must not touch\nx\n## Check\nx\n' > "$R.o/docs/tickets/002-late.md"
git -C "$R.o" add -A; git -C "$R.o" commit -qm "late stacked ticket"; git -C "$R.o" push -q origin main
o=$(sc "$R" 002); rc=$?
[ $rc = 0 ] && [ "$(git -C "$R" rev-parse ticket/002)" = "$(git -C "$R" rev-parse ticket/001)" ] && ok "cw start stacks a ticket missing from local main on ticket/001" || bad "late stacked base (rc=$rc): $o"
python3 "$P/scripts/lint-references.py" && ok "reference lint" || bad "reference lint"
off=$(python3 -c 'import json, pathlib, sys
p = pathlib.Path(sys.argv[1]); listed = {s.removeprefix("./") for s in json.load(open(p / ".claude-plugin/plugin.json"))["skills"]}
print(*sorted(listed ^ {f"skills/{f.parent.name}" for f in p.glob("skills/*/SKILL.md")} | ({"skills/troubleshoot"} - listed)))' "$P") || off="manifest check failed"
[ -z "$off" ] && ok "plugin.json registers every skill, troubleshoot included" || bad "skill registration: $off"
# skills must call cw pr/review/issues the sandbox-excluded way: python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" <sub>
lint_cw() { # stdin: skill lines; prints offenders
  grep -oE '(python3 "\$\{CLAUDE_PLUGIN_ROOT\}/scripts/cw"|(^|[^A-Za-z_-])cw["'"'"']?)[[:space:]]+(pr|review|issues|restack)\b' | grep -v '^python3' || true
}
bad_line='2. `${CLAUDE_PLUGIN_ROOT}/scripts/cw issues`.'
good_line='2. `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" issues`.'
[ -n "$(printf '%s\n' "$bad_line" | lint_cw)" ] && ok "cw lint flags the bare form" || bad "cw lint missed the bare form"
[ -z "$(printf '%s\n' "$good_line" | lint_cw)" ] && ok "cw lint passes the python3 form" || bad "cw lint flagged the python3 form"
mixed_line='1. `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" pr` or `cw pr`'
tab_line=$(printf "x 'cw'\tissues")
[ -n "$(printf '%s\n' "$mixed_line" | lint_cw)" ] && ok "cw lint flags a bare call beside a good one" || bad "cw lint missed a mixed line"
[ -n "$(printf '%s\n' "$tab_line" | lint_cw)" ] && ok "cw lint flags a quoted or tab-separated call" || bad "cw lint missed a quoted or tab call"
off=$(cat "$P"/skills/*/SKILL.md | lint_cw); [ -z "$off" ] && ok "skills call cw the sandbox-excluded way" || bad "skills use a bare cw call: $off"
# merged blocker (merge commit) gives base main even when gh fails, as inside the sandbox
M=$T/mb; mkr "$M"; git -C "$M" push -q origin main
git -C "$M" switch -qc ticket/001; echo a > "$M/a"; git -C "$M" add a; git -C "$M" commit -qm a
git -C "$M" switch -q main; git -C "$M" merge -q --no-ff -m "Merge ticket/001" ticket/001; git -C "$M" push -q origin main
git -C "$M" switch -qc ticket/002; echo b > "$M/b"; git -C "$M" add b; git -C "$M" commit -qm b
mkdir -p "$T/failgh"; printf '#!/bin/sh\nexit 1\n' > "$T/failgh/gh"; chmod +x "$T/failgh/gh"
want=$(git -C "$M" merge-base main HEAD)
got=$(cd "$M" && PATH="$T/failgh:$PATH" python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;print(L.base_branch('$M','002'))")
[ "$got" = main ] && ok "merged blocker gives base main without gh" || bad "merged blocker base: $got"
U=$T/ub; mkr "$U"; git -C "$U" switch -qc ticket/001; echo a > "$U/a"; git -C "$U" add a; git -C "$U" commit -qm a; git -C "$U" switch -q main
got=$(PATH="$T/failgh:$PATH" python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;print(L.base_branch('$U','002'))")
[ "$got" = ticket/001 ] && ok "unmerged blocker still stacks when gh fails" || bad "unmerged blocker base: $got"
# several blockers: every one counts, not only the first
MB=$T/mbl; mkr "$MB"; git -C "$MB" push -q origin main
sed -i 's/^Blocked by: #001$/Blocked by: #001, #003/' "$MB/docs/tickets/002-beta.md"
git -C "$MB" commit -qam "002 blocked by 001 and 003"; git -C "$MB" push -q origin main
git -C "$MB" switch -qc ticket/001; echo a > "$MB/a"; git -C "$MB" add a; git -C "$MB" commit -qm a
git -C "$MB" switch -q main; git -C "$MB" merge -q --no-ff -m "Merge ticket/001" ticket/001; git -C "$MB" push -q origin main
git -C "$MB" switch -qc ticket/003; echo c > "$MB/c"; git -C "$MB" add c; git -C "$MB" commit -qm c; git -C "$MB" switch -q main
bb() { (cd "$MB" && PATH="$T/failgh:$PATH" python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L
try: print(L.base_branch('$MB','002'))
except L.NoBase as e: print('NoBase:', e)" 2>&1); }
got=$(bb); [ "$got" = ticket/003 ] && ok "second blocker unmerged, first merged: stacks on the second" || bad "two blockers, first merged: $got"
git -C "$MB" branch -q -f ticket/001 main~0; git -C "$MB" switch -q ticket/001; echo a2 > "$MB/a2"; git -C "$MB" add a2; git -C "$MB" commit -qm a2; git -C "$MB" switch -q main
got=$(bb); echo "$got" | grep -q '^NoBase:.*#001.*#003' && ok "two unmerged blockers: no base, names both" || bad "two unmerged blockers: $got"
o=$(cd "$MB" && PATH="$T/failgh:$PATH" python3 "$P/scripts/cw" start 002 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q '#003' && [ -z "$(git -C "$MB" branch --list ticket/002)" ] && ok "cw start refuses a ticket with two unmerged blockers, creates nothing" || bad "start with two unmerged blockers (rc=$rc): $o"
# cw doctor flags a keyring token
o=$(cd "$T/r9" && GHAUTH=keyring CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" doctor 2>&1)
echo "$o" | grep -q '^FAIL gh auth: token in the system keyring' && ok "cw doctor fails a keyring-only gh token" || bad "doctor keyring: $o"
o=$(cd "$T/r9" && CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" doctor 2>&1)
echo "$o" | grep -q '^ok   gh auth: logged in, token in a file' && ok "cw doctor passes a file-stored gh token" || bad "doctor file token: $o"
# cw doctor fails a repo-local git identity that differs from the global one (t@t leaked from a fixture into the real repo)
printf '[user]\n\temail = me@example.org\n\tname = Me\n' > "$T/gglobal"
dr() { (cd "$1" && GIT_CONFIG_GLOBAL="$T/gglobal" CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" doctor 2>&1); }
o=$(dr "$T/r9"); echo "$o" | grep -q '^FAIL git identity: .*t@t.*me@example.org.*unset-all user.email' && ok "cw doctor fails a local user.email that differs from the global one" || bad "doctor local identity: $o"
ID=$T/idok; rm -rf "$ID"; git init -q -b main "$ID"
o=$(dr "$ID"); echo "$o" | grep -q '^ok   git identity: me@example.org' && ok "cw doctor passes with no local identity" || bad "doctor no local identity: $o"
git -C "$ID" config user.email me@example.org
o=$(dr "$ID"); echo "$o" | grep -q '^ok   git identity: me@example.org' && ok "cw doctor passes a local identity equal to the global one" || bad "doctor same identity: $o"
# 016: setup.py --refresh brings an old settings file up to the template
RF=$T/rf; mkdir -p "$RF/.claude"; (cd "$RF" && git init -q -b main . && python3 "$P/scripts/setup.py" >/dev/null)
printf '{"permissions":{"deny":["Bash(custom:*)"]},"sandbox":{"allowUnsandboxedCommands":true,"excludedCommands":["mine *"]}}\n' > "$RF/.claude/settings.json"
o=$(cd "$RF" && CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" doctor 2>&1); echo "$o" | grep -q '^FAIL settings.*lack [0-9]* template entries.*--refresh' && ok "cw doctor fails the settings line before refresh" || bad "doctor settings before: $o"
cp "$RF/.claude/settings.json" "$T/rf.good"; echo '{bad' > "$RF/.claude/settings.json"
o=$(cd "$RF" && CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" doctor 2>&1); echo "$o" | grep -q '^FAIL settings.*not valid JSON' && ok "cw doctor names invalid settings JSON" || bad "doctor bad json: $o"
cp "$T/rf.good" "$RF/.claude/settings.json"
o=$(cd "$RF" && python3 "$P/scripts/setup.py" --refresh 2>&1)
echo "$o" | grep -q 'rtk git push' && ok "refresh prints one line per entry added" || bad "refresh output: $o"
python3 - "$RF/.claude/settings.json" "$P/templates/settings.json" <<'PY' && ok "refresh adds every template entry, keeps custom rule, order and scalar" || bad "refresh merge result"
import json, sys
c, t = (json.load(open(f)) for f in sys.argv[1:])
def chk(c, t):
    for k, v in t.items():
        if isinstance(v, dict): chk(c[k], v)
        elif isinstance(v, list): assert all(x in c[k] for x in v)
chk(c, t)
assert c["permissions"]["deny"][0] == "Bash(custom:*)" and c["sandbox"]["excludedCommands"][0] == "mine *"
assert c["sandbox"]["allowUnsandboxedCommands"] is True and c["sandbox"]["enabled"] is True
PY
o=$(cd "$RF" && CW_PLUGIN_CACHE="$T/none" PATH="$T/ghbin:$PATH" GHSTUB="$GH" python3 "$P/scripts/cw" doctor 2>&1); echo "$o" | grep -q '^ok   settings' && ok "cw doctor passes the settings line after refresh" || bad "doctor settings after: $o"
b=$(md5sum "$RF/.claude/settings.json"); o=$(cd "$RF" && python3 "$P/scripts/setup.py" --refresh 2>&1)
[ -z "$o" ] && [ "$b" = "$(md5sum "$RF/.claude/settings.json")" ] && ok "second refresh prints nothing and changes nothing" || bad "second refresh: $o"
# the plugin's own repo runs its gates from scripts/ (ci.yml): refresh there adds no gates.yml and no .code/ gate scripts
SELF=$T/selfrepo; mkdir -p "$SELF"; git -C "$P" archive HEAD | tar -x -C "$SELF"; rm -f "$SELF/.github/workflows/gates.yml" "$SELF"/.code/check-*.sh "$SELF/.code/cwlib.py"
o=$(cd "$SELF" && python3 "$P/scripts/setup.py" --refresh 2>&1)
[ ! -e "$SELF/.github/workflows/gates.yml" ] && [ ! -e "$SELF/.code/check-version.sh" ] && [ ! -e "$SELF/.code/cwlib.py" ] && ok "refresh in the plugin's own repo adds no gates.yml or .code gate scripts" || bad "self refresh: $o $(ls "$SELF/.code" "$SELF/.github/workflows")"
# 020: --refresh updates the plugin's own .code/ files, never repo-owned ones
RC="$T/rc020"; mkdir -p "$RC" && echo "x = 1" > "$RC/a.py"
(cd "$RC" && python3 "$P/scripts/setup.py" >/dev/null 2>&1)
echo "# old" > "$RC/.code/lint-tickets.py"; chmod 755 "$RC/.code/lint-tickets.py"; echo "# mine" >> "$RC/AGENTS.md"
a=$(md5sum "$RC/AGENTS.md"); (cd "$RC" && python3 "$P/scripts/setup.py" >/dev/null 2>&1)
grep -q '^# old' "$RC/.code/lint-tickets.py" && ok "setup without --refresh leaves .code/ alone" || bad "plain setup overwrote .code/"
o=$(cd "$RC" && python3 "$P/scripts/setup.py" --refresh 2>&1)
cmp -s "$RC/.code/lint-tickets.py" "$P/scripts/lint-tickets.py" && echo "$o" | grep -q '\.code/lint-tickets.py' && ok "refresh overwrites an old .code/ file and names it" || bad "refresh .code: $o"
[ -x "$RC/.code/lint-tickets.py" ] && ok "refresh keeps the file mode" || bad "refresh lost mode"
[ "$a" = "$(md5sum "$RC/AGENTS.md")" ] && ok "refresh leaves a repo-owned file alone" || bad "refresh touched AGENTS.md"
o=$(cd "$RC" && python3 "$P/scripts/setup.py" --refresh 2>&1); [ -z "$o" ] && ok "second refresh of .code/ prints nothing" || bad "second refresh .code: $o"
rm "$RC/.code/lint-tickets.py"; o=$(cd "$RC" && python3 "$P/scripts/setup.py" --refresh 2>&1)
[ -f "$RC/.code/lint-tickets.py" ] && ok "refresh adds a missing .code/ file" || bad "missing .code file not added: $o"
# symlinked .code file pointing outside .code/ is not written through
echo "# outside" > "$RC/outside.py"; rm "$RC/.code/lint-tickets.py"; ln -s ../outside.py "$RC/.code/lint-tickets.py"
(cd "$RC" && python3 "$P/scripts/setup.py" --refresh >/dev/null 2>&1)
[ "$(cat "$RC/outside.py")" = "# outside" ] && ok "refresh never writes through a symlink out of .code/" || bad "refresh wrote outside .code/"
# 022: cw ci waits for the PR's checks (stub gh with a scripted queue of check results)
CI=$T/ci; CIS=$T/cis; mkdir -p "$CIS" "$T/cibin"; mkr "$CI"
cat > "$T/cibin/gh" <<'PY'
#!/usr/bin/env python3
import json, os, subprocess, sys
D, a = os.environ["CIS"], sys.argv[1:]
open(D + "/calls.log", "a").write("gh " + " ".join(a) + "\n")
def has(f): return os.path.exists(D + "/" + f)
def opt(k): return a[a.index(k) + 1] if k in a else None
if a[:2] == ["auth", "status"]: print("Logged in to github.com account t (/h/.config/gh/hosts.yml)")
elif a[:2] == ["pr", "list"]:
    head = open(D + "/head").read().strip() if has("head") else subprocess.run(["git", "rev-parse", "refs/heads/" + opt("--head")], capture_output=True, text=True).stdout.strip()
    st = open(D + "/prstate").read().strip() if has("prstate") else "OPEN"
    print("[]" if has("nopr") else json.dumps([{"number": 9, "state": st, "headRefOid": head}]))
elif a[:2] == ["pr", "checks"]:
    if has("ciauth"): print("HTTP 401: Bad credentials", file=sys.stderr); sys.exit(4)
    if has("ci502"):
        k = int(open(D + "/ci502").read())
        if k > 0: open(D + "/ci502", "w").write(str(k - 1)); print("HTTP 502: Bad Gateway", file=sys.stderr); sys.exit(1)
    if has("slow"): import time; time.sleep(30)
    q = open(D + "/checks.q").read().splitlines()
    if len(q) > 1: open(D + "/checks.q", "w").write("\n".join(q[1:]) + "\n")
    if q[0] == "NONE": print("no checks reported on the 'ticket/001' branch", file=sys.stderr); sys.exit(1)
    print(q[0]); sys.exit(0 if '"fail"' not in q[0] else 1)
elif a[:2] == ["run", "view"] and "--log-failed" in a: sys.stdout.write(open(D + "/runlog").read())
else: sys.exit(1)
PY
chmod +x "$T/cibin/gh"
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$T/cinotes" > "$T/cibin/notify-send"; chmod +x "$T/cibin/notify-send"; : > "$T/cinotes"
J='{"name":"test","bucket":"%s","link":"https://github.com/o/r/actions/runs/555/job/777"},{"name":"lint","bucket":"pass","link":"https://github.com/o/r/actions/runs/555/job/778"}'
cq() { : > "$CIS/checks.q"; for b in "$@"; do if [ "$b" = NONE ]; then echo NONE >> "$CIS/checks.q"; else printf "[$J]\n" "$b" >> "$CIS/checks.q"; fi; done; }
cic() { (cd "$CI" && CIS="$CIS" CW_CI_POLL=0.05 PATH="$T/cibin:$PATH" python3 "$P/scripts/cw" "$@" 2>"$CIS/err"); }   # stdout only; stderr in $CIS/err
cis() { python3 -c "import json;print(json.load(open('$CI/.git/coding-workflow/state/001.json')).get('$1',''))"; }
(cd "$CI" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start 001 >/dev/null 2>&1); CW1="$CI/.worktrees/ticket-001"
cq pass; o=$(cic ci 001); [ "$o" = pass ] && [ "$(cis phase)" = ci-pass ] && ok "cw ci prints pass and sets phase=ci-pass" || bad "ci pass: '$o' phase=$(cis phase)"
cq pending pending pass; : > "$CIS/calls.log"; o=$(cic ci 001); [ "$o" = pass ] && [ "$(grep -c '^gh pr checks' "$CIS/calls.log")" = 3 ] && ok "cw ci polls until the checks settle" || bad "ci polling: '$o' $(grep -c '^gh pr checks' "$CIS/calls.log")"
grep -q -- '^gh pr checks' "$CIS/calls.log" && ! grep -qE '^gh (pr (merge|edit|create)|run rerun|api)' "$CIS/calls.log" && ok "cw ci only reads" || bad "ci wrote: $(cat "$CIS/calls.log")"
cq pending; o=$(CW_CI_CALL=0.3 cic ci 001); [ "$o" = pending ] && [ "$(cis phase)" = ci ] && [ "$(cis ci_waited)" -ge 0 ] && ok "per-call limit prints pending, phase stays ci" || bad "ci per-call limit: '$o' phase=$(cis phase)"
(cd "$CI" && python3 "$P/scripts/cw" status set 001 ci_waited=1800 >/dev/null); : > "$CIS/calls.log"; o=$(cic ci 001)
[ "$o" = pending ] && [ "$(grep -c '^gh pr checks' "$CIS/calls.log")" = 1 ] && grep -q 'used up' "$CIS/err" && ok "after the 30 minute total cw ci reads once, prints pending and says the wait is used up" || bad "ci total limit: '$o' $(grep -c '^gh pr checks' "$CIS/calls.log")"
cq pass; o=$(cic ci 001); [ "$o" = pass ] && ok "after the total a settled run still prints pass" || bad "ci after total: '$o'"
(cd "$CI" && python3 "$P/scripts/cw" status set 001 ci_waited=0 >/dev/null)
touch "$CIS/slow"; cq pending; t0=$(date +%s); o=$(CW_CI_CALL=6 cic ci 001); t1=$(date +%s)
[ "$o" = pending ] && [ $((t1 - t0)) -lt 15 ] && grep -q 'timed out' "$CIS/err" && ok "a gh call that outlasts the per-call limit is cut off: pending within the limit" || bad "ci slow gh: '$o' $((t1 - t0)) s $(cat "$CIS/err")"
rm "$CIS/slow"; (cd "$CI" && python3 "$P/scripts/cw" status set 001 ci_waited=0 >/dev/null)
cq NONE; o=$(cic ci 001); [ "$o" = pass ] && grep -qi 'no checks' "$CIS/err" && ok "no checks and no workflows: pass, and says so" || bad "ci no checks: '$o' $(cat "$CIS/err")"
mkdir -p "$CW1/.github/workflows"; : > "$CW1/.github/workflows/ci.yml"; cq NONE; o=$(CW_CI_CALL=0.2 cic ci 001)
[ "$o" = pending ] && ok "no checks yet but workflows exist: pending, not pass" || bad "ci no checks with workflows: '$o'"
rm -r "$CW1/.github"
(cd "$CI" && python3 "$P/scripts/cw" status set 001 phase=pr >/dev/null)
touch "$CIS/nopr"; o=$(cic ci 001); rc=$?; [ $rc -ne 0 ] && [ -z "$o" ] && grep -q 'cw pr 001' "$CIS/err" && [ "$(cis phase)" = pr ] && ok "no PR yet: no word, exit 1, names cw pr, phase unchanged" || bad "ci no PR: rc=$rc '$o' phase=$(cis phase) $(cat "$CIS/err")"
rm "$CIS/nopr"; echo CLOSED > "$CIS/prstate"; o=$(cic ci 001); rc=$?; [ $rc -ne 0 ] && [ -z "$o" ] && ok "closed PR: no word, exit 1" || bad "ci closed PR: rc=$rc '$o'"
echo MERGED > "$CIS/prstate"; (cd "$CI" && python3 "$P/scripts/cw" status set 001 phase=ci >/dev/null); o=$(cic ci 001); rc=$?   # auto-merge landed between two polls (sim-run)
[ $rc = 0 ] && [ "$o" = pass ] && grep -q 'merged' "$CIS/err" && [ "$(cis phase)" = ci ] && ok "merged PR: pass, exit 0, says merged, phase left to cw watch" || bad "ci merged PR: rc=$rc '$o' phase=$(cis phase) $(cat "$CIS/err")"
rm "$CIS/prstate"; touch "$CIS/ciauth"; o=$(cic ci 001); rc=$?; [ $rc -ne 0 ] && [ -z "$o" ] && grep -q 401 "$CIS/err" && ok "gh errors three times in a row: exit 1 with the error" || bad "ci gh error: rc=$rc '$o' $(cat "$CIS/err")"
rm "$CIS/ciauth"
echo 5 > "$CIS/ci502"; cq pass; o=$(CW_GH_WAIT=30 cic ci 001); rc=$?; rm -f "$CIS/ci502"
[ $rc = 0 ] && [ "$o" = pass ] && ok "cw ci waits out a GitHub outage (5 errors in a row) instead of failing" || bad "ci 502 streak: rc=$rc '$o' $(cat "$CIS/err")"
echo 999 > "$CIS/ci502"; cq pass; o=$(CW_GH_WAIT=1 cic ci 001); rc=$?; rm -f "$CIS/ci502"
[ $rc != 0 ] && grep -qi 'unreachable' "$CIS/err" && ok "an outage longer than CW_GH_WAIT stops cw ci and says GitHub is unreachable" || bad "ci long outage: rc=$rc $(cat "$CIS/err")"
# --log: only the failed job's error lines
printf 'test\tSet up job\t2026-12-11T10:00:00.1Z ##[group]Run actions/checkout\ntest\tRun tests\t2026-12-11T10:00:01.0Z shell: /usr/bin/bash -e {0}\ntest\tRun tests\t2026-12-11T10:00:02.0Z collected 3 items\ntest\tRun tests\t2026-12-11T10:00:03.0Z FAILED tests/test_a.py::test_x - AssertionError: 1 != 2\ntest\tRun tests\t2026-12-11T10:00:04.0Z ##[error]Process completed with exit code 1.\n' > "$CIS/runlog"
cq fail; o=$(cic ci 001 --log)
[ "$(echo "$o" | grep -c .)" = 3 ] && echo "$o" | grep -q 'FAILED tests/test_a.py::test_x' && echo "$o" | grep -q 'run 555' && ! echo "$o" | grep -qE 'checkout|collected|2026-12-11|lint|shell:' && ok "cw ci --log prints a header and only the error lines, trimmed" || bad "ci --log: $o"
cq pass; o=$(cic ci 001 --log); rc=$?; [ $rc = 0 ] && [ -z "$o" ] && ok "cw ci --log on a passing PR prints nothing and exits 0" || bad "ci --log pass: rc=$rc '$o'"
mv "$CIS/runlog" "$CIS/runlog.keep"; cq fail; o=$(cic ci 001 --log); rc=$?; mv "$CIS/runlog.keep" "$CIS/runlog"
[ $rc = 1 ] && grep -q 'gh run view failed' "$CIS/err" && ok "cw ci --log exits 1 when the log cannot be read" || bad "ci --log unreadable: rc=$rc '$o' $(cat "$CIS/err")"
# fail, fix, pass: a new head that GitHub has not seen yet is pending; a rerun on the same head is not a fix attempt
(cd "$CI" && python3 "$P/scripts/cw" status set 001 ci_failed= phase=pr >/dev/null)
cq fail; o=$(cic ci 001); [ "$o" = fail ] && [ "$(cis phase)" = ci ] && ok "cw ci prints fail, phase stays ci" || bad "ci fail: '$o' phase=$(cis phase)"
o=$(cic ci 001); [ "$o" = fail ] && [ "$(cis phase)" = ci ] && ok "a failed rerun on the same commit is not a fix attempt" || bad "ci rerun: '$o' phase=$(cis phase)"
(cd "$CI" && python3 "$P/scripts/cw" status set 001 ci_rerun=wait >/dev/null); cq fail pass; o=$(cic ci 001)
[ "$o" = pass ] && [ "$(cis ci_rerun)" = done ] && ok "right after a rerun, a stale fail is ignored until the new attempt shows" || bad "ci rerun grace: '$o' ci_rerun=$(cis ci_rerun)"
cq fail; (cd "$CI" && python3 "$P/scripts/cw" status set 001 phase=pr >/dev/null)
OLD=$(git -C "$CW1" rev-parse HEAD); git -C "$CW1" commit -q --allow-empty -m "fix 1"; echo "$OLD" > "$CIS/head"; cq pass
o=$(CW_CI_CALL=0.2 cic ci 001); [ "$o" = pending ] && grep -q 'cw pr 001' "$CIS/err" && ok "PR head behind the local commit: pending, names cw pr" || bad "ci stale head: '$o' $(cat "$CIS/err")"
rm "$CIS/head"; o=$(cic ci 001); [ "$o" = pass ] && [ "$(cis phase)" = ci-pass ] && ok "fail, fix, push, pass ends at ci-pass" || bad "ci after fix: '$o' phase=$(cis phase)"
# two failed fix attempts: blocked-ci on the third failing commit
(cd "$CI" && python3 "$P/scripts/cw" status set 001 phase=pr >/dev/null); cq fail
o=$(cic ci 001); [ "$o" = fail ] && [ "$(cis phase)" = ci ] && ok "second failing commit: still ci" || bad "ci 2nd failing commit: '$o' phase=$(cis phase)"
git -C "$CW1" commit -q --allow-empty -m "fix 2"; o=$(cic ci 001)
[ "$o" = fail ] && [ "$(cis phase)" = blocked-ci ] && grep -q 'blocked' "$CIS/err" && [ "$(cis notify_pending)" = "[]" ] && ok "2 failed fix attempts: phase=blocked-ci, notified, fail printed, reason on stderr" || bad "ci blocked: '$o' phase=$(cis phase) $(cat "$CIS/err")"
cic ci 001 >/dev/null; cic ci 001 >/dev/null
[ "$(grep -c blocked-ci "$T/cinotes")" = 1 ] && [ "$(cis phase)" = blocked-ci ] && ok "polling the same failed commit again sends no second notification" || bad "ci repeat notifications: $(cat "$T/cinotes")"
o=$(cd "$CI" && python3 "$P/scripts/cw" status show); echo "$o" | grep -E '^ 001 ' | grep -q 'BLOCKED-CI' && ok "cw status shows blocked-ci prominently" || bad "status blocked-ci: $o"
# cw start with phase=ci resumes at step 8; any other phase starts over
(cd "$CI" && python3 "$P/scripts/cw" status set 001 phase=ci >/dev/null)
o=$(cd "$CI" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start 001 2>&1 | grep ARGS); [ "$o" = "ARGS: --model sonnet --effort high --advisor opus /code:build 001 --resume-ci" ] && [ "$(cis phase)" = ci ] && ok "cw start at phase=ci passes --resume-ci and keeps phase=ci" || bad "start resume: '$o' phase=$(cis phase)"
(cd "$CI" && python3 "$P/scripts/cw" status set 001 phase=blocked-ci >/dev/null)
o=$(cd "$CI" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start 001 2>&1 | grep ARGS); [ "$o" = "ARGS: --model sonnet --effort high --advisor opus /code:build 001" ] && [ "$(cis phase)" = queued ] && ok "cw start at another phase starts over" || bad "start no resume: '$o' phase=$(cis phase)"
# cw pr on an existing PR: updates the body when the body file changed, keeps Closes
mkdir -p "$CI/.git/coding-workflow/state"; printf '## Summary\nx\n' > "$CI/.git/coding-workflow/state/001.pr.md"
cat > "$T/cibin/gh" <<GH
#!/bin/sh
echo "gh \$*" >> "$CIS/calls.log"
case "\$1 \$2" in
  "auth status") echo "Logged in to github.com account t (/h/.config/gh/hosts.yml)" ;;
  "pr list") echo '[{"number":9,"url":"https://example.test/pull/9"}]' ;;
esac
GH
printf '#!/bin/sh\nif [ "$1" = push ]; then exit 0; fi\nexec %s "$@"\n' "$REAL_GIT" > "$T/cibin/git"; chmod +x "$T/cibin/git"
(cd "$CI" && python3 "$P/scripts/cw" status set 001 pr_body= >/dev/null); : > "$CIS/calls.log"
cic pr 001 >/dev/null; [ "$(grep -c '^gh pr edit' "$CIS/calls.log")" = 0 ] && ok "cw pr on an old PR with no stored body hash edits nothing" || bad "pr edit without hash: $(cat "$CIS/calls.log")"
cic pr 001 >/dev/null; [ "$(grep -c '^gh pr edit' "$CIS/calls.log")" = 0 ] && ok "cw pr rerun with the same body edits nothing" || bad "pr edit same body: $(cat "$CIS/calls.log")"
printf '## Summary\nx\n\nCI fix: pin the lint version\n' > "$CI/.git/coding-workflow/state/001.pr.md"; cic pr 001 >/dev/null
grep -q "^gh pr edit 9 --body-file $CI/.git/coding-workflow/state/001.pr.md$" "$CIS/calls.log" && ok "cw pr rerun with a changed body updates the PR body" || bad "pr edit changed body: $(cat "$CIS/calls.log")"
# ticket number padding (027)
o=$(cd "$CI" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start 1 2>&1 | grep ARGS); [ "$o" = "ARGS: --model sonnet --effort high --advisor opus /code:build 001" ] && ok "cw start 1 acts as ticket 001" || bad "start 1: '$o'"
cic status set 5 phase=ci >/dev/null; [ "$(cic status base 5 >/dev/null; cd "$CI" && python3 "$P/scripts/cw" status show 2>&1 | grep -c '^005\b')" -ge 1 ] || ls "$CI/.git/coding-workflow/state/" | grep -q '^005\.' && ok "cw status set 5 writes state 005" || bad "status set 5"
a=$(cic ci 001; cat "$CIS/err"); b=$(cic ci 1; cat "$CIS/err"); [ "$a" = "$b" ] && ok "cw ci 1 acts as ci 001" || bad "ci 1: '$a' vs '$b'"
[ "$(cic status base 1)" = "$(cic status base 001)" ] && ok "cw status base 1 equals 001" || bad "status base 1"
for bad_n in 0023 abc -1 "" ٢٧; do
  before=$(cd "$CI" && git branch --list 'ticket/*' | wc -l; ls .worktrees "$CI/.git/coding-workflow/state")
  o=$(cd "$CI" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start "$bad_n" 2>&1); rc=$?
  after=$(cd "$CI" && git branch --list 'ticket/*' | wc -l; ls .worktrees "$CI/.git/coding-workflow/state")
  [ $rc -ne 0 ] && [ "$before" = "$after" ] && echo "$o" | grep -q "ticket number must be 1 to 3 digits, got '$bad_n'" && ok "cw start '$bad_n' refused" || bad "start '$bad_n': rc=$rc $o"
done
# 026: cw restack. Fixture: ticket/001 squash-merged into main (its branch deleted), ticket/002 stacked on it and pushed.
RSB=$T/rsbin; mkdir -p "$RSB"
cat > "$RSB/gh" <<'PY'
#!/usr/bin/env python3
import json, os, sys
D, a = os.environ["RSD"], sys.argv[1:]
open(D + "/log", "a").write(" ".join(a) + "\n")
def opt(k): return a[a.index(k) + 1] if k in a else None
if a[:2] == ["auth", "status"]: print("Logged in to github.com account t (/h/.config/gh/hosts.yml)")
elif a[:2] == ["pr", "list"]:
    if opt("--state") == "merged" and os.path.exists(D + "/mergedfail"): sys.exit(1)
    if opt("--state") == "merged":
        print("[]" if os.path.exists(D + "/nomerge") or opt("--head") != "ticket/001" else json.dumps([{"number": 5, "headRefOid": open(D + "/b_oid").read().strip(), "baseRefName": os.environ.get("RSBASE", "main")}]))
    else: print(open(D + "/open").read() if os.path.exists(D + "/open") else "[]")
elif a[:2] == ["pr", "edit"] and os.path.exists(D + "/open"): open(D + "/order", "a").write("edit\n"); (lambda prs: open(D + "/open", "w").write(json.dumps([{**p, "baseRefName": opt("--base")} for p in prs])))(json.loads(open(D + "/open").read()))
elif a[:2] == ["pr", "edit"]: pass
else: sys.exit(1)
PY
# git wrapper: logs every push; with LB set, a competing push to ticket/002 lands just before the real one
printf '#!/bin/sh\nif [ "$1" = push ]; then echo "git $*" >> "$RSD/pushes"; echo push >> "$RSD/order"; [ -z "${LB:-}" ] || "%s" -C "$LB" push -q origin ticket/002; fi\nexec "%s" "$@"\n' "$REAL_GIT" "$REAL_GIT" > "$RSB/git"
chmod +x "$RSB/gh" "$RSB/git"
mkrs() { # dir checkrc [conflict]: sets S RSD W2; $RSD/b_oid is the merged blocker's tip
  S=$1; RSD=$1.d; W2=$S/.worktrees/ticket-002; rm -rf "$RSD"; mkdir -p "$RSD"; mkr "$S"
  printf '#!/bin/sh\nexit %s\n' "$2" > "$S/check"; chmod +x "$S/check"
  git -C "$S" add -A; git -C "$S" commit -qm check; git -C "$S" push -q origin main
  [ "${4:-}" = pj ] && { mkdir -p "$S/.claude-plugin"; printf '{\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$S/.claude-plugin/plugin.json"; git -C "$S" add -A; git -C "$S" commit -qm pj; git -C "$S" push -q origin main; }
  git -C "$S" switch -qc ticket/001; echo a > "$S/a"; git -C "$S" add a; git -C "$S" commit -qm a; git -C "$S" push -q origin ticket/001
  git -C "$S" rev-parse HEAD > "$RSD/b_oid"; git -C "$S" switch -q main
  git -C "$S" worktree add -q -b ticket/002 "$W2" ticket/001
  if [ "${3:-}" = conflict ]; then echo a2 > "$W2/a"; git -C "$W2" commit -qam a2; else echo b > "$W2/b"; git -C "$W2" add b; git -C "$W2" commit -qm b; fi
  [ "${4:-}" = pj ] && { sed -i 's/0.2.12/0.2.13/' "$W2/.claude-plugin/plugin.json"; git -C "$W2" commit -qam "Version 0.2.13"; }
  git -C "$W2" push -q origin ticket/002
  git -C "$S" merge -q --squash ticket/001; git -C "$S" commit -qm "squash 001"
  [ "${4:-}" = pj ] && { sed -i 's/0.2.12/0.2.20/' "$S/.claude-plugin/plugin.json"; git -C "$S" commit -qam "main version"; }
  [ "${3:-}" = conflict ] && { echo amain > "$S/a"; git -C "$S" commit -qam "main edits a"; }
  git -C "$S" push -q origin main
  git -C "$S" update-ref -d refs/heads/ticket/001; git --git-dir="$S.git" update-ref -d refs/heads/ticket/001   # merged and both branches deleted
  git -C "$S" fetch -q --prune origin; }
rs() { (cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" LB="${LB:-}" RSBASE="${RSBASE:-main}" python3 "$P/scripts/cw" restack "$@" 2>&1); }
rst() { python3 -c "import json;print(json.load(open('$S/.git/coding-workflow/state/002.json')).get('$1',''))"; }
mkrs "$T/rs1" 0; OLDR=$(git --git-dir="$S.git" rev-parse ticket/002); OLDH=$(git -C "$W2" rev-parse HEAD)
mkdir -p "$S/.git/coding-workflow/state"; printf '## Summary\nx\n' > "$S/.git/coding-workflow/state/002.pr.md"
echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"
(cd "$S" && python3 "$P/scripts/cw" status set 002 phase=green >/dev/null)
o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD)" = b ] && [ "$(git -C "$W2" merge-base HEAD origin/main)" = "$(git -C "$W2" rev-parse origin/main)" ] && ok "restack of a squash-merged blocker leaves only the ticket's own commit on origin/main" || bad "restack squash: rc=$rc $o"
[ "$(git --git-dir="$S.git" rev-parse ticket/002)" = "$(git -C "$W2" rev-parse HEAD)" ] && [ "$(git -C "$W2" rev-parse HEAD)" != "$OLDH" ] && echo "$o" | grep -q "old tip $OLDH" && ok "restack pushes the rebased tip and prints the old and new tip" || bad "restack push/tips: $o"
[ "$(wc -l < "$RSD/pushes")" = 1 ] && grep -qx "git push --no-follow-tags --force-with-lease=refs/heads/ticket/002:$OLDR origin ticket/002:ticket/002" "$RSD/pushes" && ! grep -q main "$RSD/pushes" && ok "the push is --force-with-lease to ticket/002 only, leased on the remote tip" || bad "restack push args: $(cat "$RSD/pushes")"
grep -qx 'pr edit 9 --base main' "$RSD/log" && ok "restack retargets a PR that points at the blocker's branch" || bad "restack retarget: $(cat "$RSD/log")"
[ "$(tr '\n' ' ' < "$RSD/order")" = "edit push " ] && ok "restack retargets the PR before it pushes, so the push (synchronize) arms auto-merge" || bad "restack order (sim-run: a stacked PR stayed unarmed): $(tr '\n' ' ' < "$RSD/order")"
[ "$(rst phase)" = green ] && ok "restack leaves the phase unchanged" || bad "restack phase: $(rst phase)"
grep -q 'Branch rewrite: `cw restack`' "$S/.git/coding-workflow/state/002.pr.md" && ok "restack notes the branch rewrite in the PR body file" || bad "restack pr.md: $(cat "$S/.git/coding-workflow/state/002.pr.md")"
: > "$RSD/pushes"; : > "$RSD/log"; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ ! -s "$RSD/pushes" ] && ! grep -q 'pr edit' "$RSD/log" && echo "$o" | grep -q 'nothing to do' && ok "restack of an already restacked branch is a no-op, no push" || bad "restack rerun: rc=$rc $o $(cat "$RSD/pushes")"
# the blocker merged with a merge commit
MC=$T/rs2; mkrs "$MC" 0; git -C "$MC" reset -q --hard "$(git -C "$MC" rev-parse origin/main~1)"   # back to the pre-squash main
git -C "$MC" merge -q --no-ff -m "Merge ticket/001" "$(cat "$MC.d/b_oid")"; git -C "$MC" push -q -f origin main; git -C "$MC" fetch -q origin
S=$MC; RSD=$MC.d; W2=$MC/.worktrees/ticket-002; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD)" = b ] && ok "restack of a merge-commit blocker keeps only the ticket's own commit" || bad "restack merge commit: rc=$rc $o"
# conflict: the branch stays exactly as it was, phase blocked-rebase, files named
mkrs "$T/rs3" 0 conflict; OLDH=$(git -C "$W2" rev-parse HEAD); : > "$RSD/pushes"
o=$(rs 002); rc=$?
[ $rc != 0 ] && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ -z "$(git -C "$W2" status --porcelain --untracked-files=no)" ] && [ ! -d "$(git -C "$W2" rev-parse --git-path rebase-merge)" ] && ok "restack conflict aborts and leaves the branch as it was" || bad "restack conflict state: rc=$rc $o"
[ "$(rst phase)" = blocked-rebase ] && echo "$o" | grep -qx 'a' && echo "$o" | grep -q 'PR:' && [ ! -s "$RSD/pushes" ] && ok "restack conflict sets blocked-rebase, names the files and the PR, pushes nothing" || bad "restack conflict report: phase=$(rst phase) $o"
# restack never runs the ticket's ./check (it runs outside the sandbox; CI checks the pushed branch): a failing check does not stop it
mkrs "$T/rs4" 1; : > "$RSD/pushes"; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ -s "$RSD/pushes" ] && [ "$(git --git-dir="$S.git" rev-parse ticket/002)" = "$(git -C "$W2" rev-parse HEAD)" ] && ! echo "$o" | grep -q 'check full' && ok "restack does not run the ticket's ./check outside the sandbox; CI checks the pushed branch" || bad "restack ran the check: rc=$rc $o"
# lease rejected: someone pushes between the fetch and the push
mkrs "$T/rs5" 0; git clone -q "$S.git" "$T/lb5"; git -C "$T/lb5" switch -q ticket/002; git -C "$T/lb5" -c user.email=o@o -c user.name=o commit -q --allow-empty -m theirs
(cd "$S" && python3 "$P/scripts/cw" status set 002 phase=green >/dev/null); echo '[{"number":9,"url":"u","baseRefName":"ticket/001"}]' > "$RSD/open"
o=$(LB=$T/lb5 rs 002); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi 'rejected' && grep -q '"baseRefName": "ticket/001"' "$RSD/open" && [ "$(rst phase)" = green ] && [ "$(git --git-dir="$S.git" rev-parse ticket/002)" = "$(git -C "$T/lb5" rev-parse HEAD)" ] && ok "restack with a rejected lease stops, leaves the PR on the blocker's branch, keeps their push" || bad "restack lease: rc=$rc $o"
# someone already pushed before the fetch: stop before rebasing
mkrs "$T/rs6" 0; git clone -q "$S.git" "$T/lb6"; git -C "$T/lb6" switch -q ticket/002; git -C "$T/lb6" -c user.email=o@o -c user.name=o commit -q --allow-empty -m theirs; git -C "$T/lb6" push -q origin ticket/002
OLDH=$(git -C "$W2" rev-parse HEAD); o=$(rs 002); rc=$?
[ $rc != 0 ] && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ ! -s "$RSD/pushes" ] && ok "restack stops when the remote branch has commits the local one lacks" || bad "restack remote ahead: rc=$rc $o"
# several blockers: restack follows the blocker whose branch the PR targets
mkrs "$T/rs9" 0; sed -i 's/^Blocked by: #001$/Blocked by: #003, #001/' "$W2/docs/tickets/002-beta.md"; git -C "$W2" commit -qam "002 also blocked by 003"; git -C "$W2" push -q origin ticket/002
o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD | sort | tr '\n' ' ')" = "002 also blocked by 003 b " ] && ok "restack with several blockers and no PR on a blocker branch follows the merged one the branch sits on" || bad "restack several, no PR: rc=$rc $o"
mkrs "$T/rs9x" 0; sed -i 's/^Blocked by: #001$/Blocked by: #003, #001/' "$W2/docs/tickets/002-beta.md"; git -C "$W2" commit -qam "002 also blocked by 003"; git -C "$W2" push -q origin ticket/002
echo '[{"number":9,"url":"u","baseRefName":"main"}]' > "$RSD/open"; o=$(rs 002); rc=$?   # sim-run 2: the blocker merged before the PR opened, so it targets main
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD | sort | tr '\n' ' ')" = "002 also blocked by 003 b " ] && ok "restack with several blockers and a PR on main follows the merged blocker the branch sits on" || bad "restack several, PR on main: rc=$rc $o"
mkrs "$T/rs9y" 0; sed -i 's/^Blocked by: #001$/Blocked by: #003, #001/' "$W2/docs/tickets/002-beta.md"; git -C "$W2" commit -qam "002 also blocked by 003"; git -C "$W2" push -q origin ticket/002
echo '[{"number":9,"url":"u","baseRefName":"ticket/001"}]' > "$RSD/open"; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD | sort | tr '\n' ' ')" = "002 also blocked by 003 b " ] && grep -qx 'pr edit 9 --base main' "$RSD/log" && ok "restack with several blockers follows the one the PR targets" || bad "restack several via PR base: rc=$rc $o"
# refusals change nothing
mkrs "$T/rs7" 0; OLDH=$(git -C "$W2" rev-parse HEAD)
touch "$RSD/nomerge"; o=$(rs 002); rc=$?; rm "$RSD/nomerge"
[ $rc != 0 ] && echo "$o" | grep -q 'not merged' && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ ! -s "$RSD/pushes" ] && ok "restack refuses when the blocker's PR is not merged" || bad "restack unmerged: rc=$rc $o"
sed -i 's/^Blocked by:.*/Blocked by: none/' "$W2/docs/tickets/002-beta.md"; o=$(rs 002); rc=$?; git -C "$W2" checkout -q -- docs
[ $rc != 0 ] && echo "$o" | grep -q 'not stacked' && [ ! -s "$RSD/pushes" ] && ok "restack refuses a ticket that is not stacked" || bad "restack not stacked: rc=$rc $o"
echo dirty >> "$W2/b"; o=$(rs 002); rc=$?; git -C "$W2" checkout -q -- b
[ $rc != 0 ] && echo "$o" | grep -q 'uncommitted' && [ ! -s "$RSD/pushes" ] && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && ok "restack refuses a dirty worktree" || bad "restack dirty: rc=$rc $o"
git -C "$W2" switch -q --detach; o=$(rs 002); rc=$?; git -C "$W2" switch -q ticket/002
[ $rc != 0 ] && echo "$o" | grep -q 'ticket/002 checked out' && [ ! -s "$RSD/pushes" ] && ok "restack refuses a worktree not on ticket/NNN" || bad "restack wrong branch: rc=$rc $o"
# a blocker merged into another ticket branch is not merged into main
mkrs "$T/rs8" 0; OLDH=$(git -C "$W2" rev-parse HEAD); o=$(RSBASE=ticket/000 rs 002); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'not merged into main' && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ ! -s "$RSD/pushes" ] && ok "restack refuses a blocker merged into a branch other than main" || bad "restack base not main: rc=$rc $o"
# untracked work, and merge commits above the blocker, are refused
echo new > "$W2/new.txt"; o=$(rs 002); rc=$?; rm "$W2/new.txt"
[ $rc != 0 ] && echo "$o" | grep -q 'untracked' && [ ! -s "$RSD/pushes" ] && ok "restack refuses an untracked file in the worktree" || bad "restack untracked: rc=$rc $o"
git -C "$W2" switch -q -c side; echo s > "$W2/s"; git -C "$W2" add s; git -C "$W2" commit -qm side; git -C "$W2" switch -q ticket/002; git -C "$W2" merge -q --no-ff -m "merge side" side
OLDH=$(git -C "$W2" rev-parse HEAD); o=$(rs 002); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'merge commits' && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ ! -s "$RSD/pushes" ] && ok "restack refuses a ticket history with merge commits" || bad "restack merges: rc=$rc $o"
# sim-run 2: a ticket started from main after its blocker merged is not stacked: restack has nothing to do (a session that ran
# it, as the build skill says for a merged blocker, stopped on "holds commits of origin/main")
mkrs "$T/rs10" 0; git -C "$W2" reset -q --hard origin/main; echo c > "$W2/c"; git -C "$W2" add c; git -C "$W2" commit -qm c; git -C "$W2" push -q -f origin ticket/002
echo z > "$S/z"; git -C "$S" add z; git -C "$S" commit -qm "main moves"; git -C "$S" push -q origin main; git -C "$S" fetch -q origin
echo '[{"number":9,"url":"u","baseRefName":"main"}]' > "$RSD/open"; : > "$RSD/pushes"; OLDH=$(git -C "$W2" rev-parse HEAD); o=$(rs 002); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'not stacked' && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ ! -s "$RSD/pushes" ] && ok "restack of a ticket started from main after its blocker merged does nothing and exits 0" || bad "restack not stacked: rc=$rc $o"
# the blocker advanced after 002 started: its own commits are still the only ones replayed
mkrs "$T/rs9" 0; git -C "$S" worktree add -q "$T/rs9b" -b adv "$(cat "$RSD/b_oid")"; echo late > "$T/rs9b/late"; git -C "$T/rs9b" add late; git -C "$T/rs9b" commit -qm late
git -C "$T/rs9b" rev-parse HEAD > "$RSD/b_oid"; git -C "$S" fetch -q "$T/rs9b" adv   # the merged PR's head is a commit 002 never had
o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD)" = b ] && ok "restack with a blocker that advanced after the ticket started replays only the ticket's commits" || bad "restack advanced blocker: rc=$rc $o"
# hook and settings: the restack push passes, main pushes and merges stay denied, the call has one canonical form
expect "hook allows git push --force-with-lease origin ticket/001" 0 pm 'git push --force-with-lease origin ticket/001'
expect "hook allows the leased refspec push" 0 pm 'git push --force-with-lease=refs/heads/ticket/001:abc123 origin ticket/001:ticket/001'
expect "hook denies a force push naming main" 2 pm 'git push --force-with-lease origin ticket/001:main'
expect "hook still denies git push origin main" 2 pm 'git push origin main'
expect "hook still denies gh pr merge" 2 pm 'gh pr merge 1'
expect "hook blocks a bare cw restack" 2 pm 'cw restack 001'
expect "hook passes the canonical cw restack" 0 pm 'python3 "/x/scripts/cw" restack 001'
expect "hook passes the rtk canonical cw restack" 0 pm 'rtk python3 "/x/scripts/cw" restack 001'
python3 - "$P/templates/settings.json" <<'PY' && ok "settings exclude cw restack in the plain, quoted and rtk forms" || bad "settings lack a restack exclusion"
import json, sys
ex = json.load(open(sys.argv[1]))["sandbox"]["excludedCommands"]
for r in ('python3 */scripts/cw restack *', 'python3 "*/scripts/cw" restack *', 'rtk python3 */scripts/cw restack *', 'rtk python3 "*/scripts/cw" restack *'):
    assert r in ex, r
PY
# 032: cw sync. Fixture: ticket/001 at phase pr with an open PR, one commit above main; main then moves (stub gh and git wrapper of the restack tests)
sy() { (cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" sync "$@" 2>&1); }
pushed001() { [ "$(cat "$RSD/pushes")" = "git push --no-follow-tags origin $(git -C "$W1" rev-parse HEAD):refs/heads/ticket/001" ]; }
syst() { python3 -c "import json;print(json.load(open('$S/.git/coding-workflow/state/001.json')).get('$1',''))"; }
pjv() { git --git-dir="$S.git" show "$1:.claude-plugin/plugin.json" | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])'; }
mksy() { # dir checkrc mode(clean|vconf|real) [nopj]: main moves after the ticket; vconf: both bump the version; real: both edit f
  S=$1; RSD=$1.d; W1=$S/.worktrees/ticket-001; rm -rf "$RSD"; mkdir -p "$RSD"; mkr "$S"
  echo base > "$S/f"; printf '#!/bin/sh\nexit %s\n' "$2" > "$S/check"; chmod +x "$S/check"
  [ "${4:-}" = nopj ] || { mkdir -p "$S/.claude-plugin"; printf '{\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$S/.claude-plugin/plugin.json"; }
  git -C "$S" add -A; git -C "$S" commit -qm base; git -C "$S" push -q origin main
  git -C "$S" worktree add -q -b ticket/001 "$W1" main
  if [ "$3" = real ]; then echo ticket > "$W1/f"; else echo a > "$W1/a"; git -C "$W1" add a; fi
  git -C "$W1" commit -qam a
  [ "$3" = vconf ] && { sed -i 's/0.2.12/0.2.13/' "$W1/.claude-plugin/plugin.json"; git -C "$W1" commit -qam "Version 0.2.13"; }
  git -C "$W1" push -q origin ticket/001
  MODE=$3 syfwd main2
  echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"main","state":"OPEN"}]' > "$RSD/open"
  (cd "$S" && python3 "$P/scripts/cw" status set 001 phase=pr >/dev/null); }
syfwd() { # msg: main moves by one commit; $MODE (the fixture's mode) decides what it touches
  if [ -f "$S/.claude-plugin/plugin.json" ]; then sed -i "s/\"version\": \"[0-9.]*\"/\"version\": \"0.2.14\"/" "$S/.claude-plugin/plugin.json"; fi
  if [ "${MODE:-}" = real ]; then echo main > "$S/f"; else echo "$1" > "$S/m"; git -C "$S" add m; fi
  git -C "$S" commit -qam "$1"; git -C "$S" push -q origin main; }
mksy "$T/sy1" 0 clean
OLDY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"
o=$(sy); rc=$?
[ $rc = 0 ] && [ "$(git --git-dir="$S.git" rev-parse ticket/001)" = "$(git -C "$W1" rev-parse HEAD)" ] && [ "$(git -C "$W1" rev-list --parents -n1 HEAD | wc -w)" = 3 ] && ok "sync merges origin/main into the ticket and pushes the merge commit" || bad "sync clean: rc=$rc $o"
[ "$(pjv ticket/001)" = 0.2.15 ] && ok "sync sets the version to main's plus one patch" || bad "sync version: $(pjv ticket/001)"
pushed001 && ok "sync pushes the merge commit to ticket/001 only, by commit id, without force" || bad "sync push: $(cat "$RSD/pushes")"
[ "$(syst phase)" = pr ] && ok "sync leaves the phase unchanged" || bad "sync phase: $(syst phase)"
NEWY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"; o=$(sy 001); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W1" rev-parse HEAD)" = "$NEWY" ] && [ ! -s "$RSD/pushes" ] && echo "$o" | grep -q 'up to date' && ok "a second sync is a no-op: no new tip, no push" || bad "sync rerun: rc=$rc $o"
# both sides bumped the version: the conflict is the version line only
mksy "$T/sy2" 0 vconf; : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && [ "$(pjv ticket/001)" = 0.2.15 ] && [ "$(git --git-dir="$S.git" rev-parse ticket/001)" = "$(git -C "$W1" rev-parse HEAD)" ] && [ "$(git -C "$W1" rev-list --parents -n1 HEAD | wc -w)" = 3 ] && ! git -C "$W1" grep -q '<<<<<<<' HEAD -- .claude-plugin && pushed001 && ok "sync resolves a version-only conflict: main's version plus one patch, merge commit pushed" || bad "sync vconf: rc=$rc v=$(pjv ticket/001) $o"
# rerere on (a user's global setting) with a recorded resolution of the same version conflict: sync's merge ignores it (034 was blocked)
mksy "$T/sy2r" 0 vconf; git -C "$S" config rerere.enabled true; git -C "$S" config rerere.autoUpdate true
git -C "$W1" fetch -q origin; git -C "$W1" merge -q origin/main >/dev/null 2>&1; printf '{\n  "name": "x",\n  "version": "0.9.9"\n}\n' > "$W1/.claude-plugin/plugin.json"
git -C "$W1" add -A; git -C "$W1" commit -qm seed >/dev/null; git -C "$W1" reset -q --hard HEAD~1; [ -n "$(ls "$S/.git/rr-cache" 2>/dev/null)" ] || bad "rerere fixture recorded nothing"
: > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && [ "$(pjv ticket/001)" = 0.2.15 ] && pushed001 && ok "sync ignores rerere's recorded resolutions (rerere.enabled=true)" || bad "sync with rerere: rc=$rc v=$(pjv ticket/001) $o"
# a real conflict: the branch stays exactly as it was
mksy "$T/sy3" 0 real; OLDY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc != 0 ] && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ -z "$(git -C "$W1" status --porcelain --untracked-files=no)" ] && ! git -C "$W1" rev-parse -q --verify MERGE_HEAD >/dev/null && ok "sync with a real conflict aborts and leaves the branch as it was" || bad "sync real conflict state: rc=$rc $o"
[ "$(syst phase)" = blocked-sync ] && echo "$o" | grep -qx 'f' && echo "$o" | grep -q 'https://example.test/pull/9' && [ ! -s "$RSD/pushes" ] && ok "sync conflict sets blocked-sync, names the files and the PR, pushes nothing" || bad "sync conflict report: phase=$(syst phase) $o"
# a conflict in plugin.json that is not only the version
mksy "$T/sy4" 0 vconf; git -C "$W1" reset -q --hard HEAD~1; sed -i 's/"name": "x"/"name": "ours"/; s/0.2.12/0.2.13/' "$W1/.claude-plugin/plugin.json"; git -C "$W1" commit -qam "ours"; git -C "$W1" push -qf origin ticket/001
(cd "$S" && sed -i 's/"name": "x"/"name": "theirs"/' .claude-plugin/plugin.json && git commit -qam "theirs" && git push -q origin main)
OLDY=$(git -C "$W1" rev-parse HEAD); o=$(sy); rc=$?
[ $rc != 0 ] && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ "$(syst phase)" = blocked-sync ] && echo "$o" | grep -q 'plugin.json' && ok "sync does not resolve a plugin.json conflict that is more than the version" || bad "sync pj conflict: rc=$rc $o"
# sync never runs the ticket's ./check (cw watch runs it outside the sandbox with the user's credentials; CI checks the pushed merge)
mksy "$T/sy5" 1 clean; : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && pushed001 && [ "$(syst phase)" != blocked-sync ] && ! echo "$o" | grep -q 'check full' && ok "sync does not run the ticket's ./check outside the sandbox; it pushes the merge for CI to check" || bad "sync ran the check: rc=$rc phase=$(syst phase) $o"
# skips, each with its reason
mksy "$T/sy6" 0 clean; OLDY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"
sleep 60 & LIVE=$!; (cd "$S" && python3 "$P/scripts/cw" status set 001 pid=$LIVE >/dev/null); o=$(sy); rc=$?; kill $LIVE; wait $LIVE 2>/dev/null
[ $rc = 0 ] && echo "$o" | grep -q '001: skipped: its session is live' && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ ! -s "$RSD/pushes" ] && ok "sync skips a ticket whose session is live and says why" || bad "sync live: rc=$rc $o"
(cd "$S" && python3 "$P/scripts/cw" status set 001 pid=999999999 >/dev/null); echo x >> "$W1/a"; o=$(sy 001); rc=$?; git -C "$W1" checkout -q -- a
[ $rc = 0 ] && echo "$o" | grep -q '001: skipped: uncommitted changes' && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ ! -s "$RSD/pushes" ] && ok "sync skips a dirty worktree and says why" || bad "sync dirty: rc=$rc $o"
(cd "$S" && python3 "$P/scripts/cw" status set 001 phase=green >/dev/null); o=$(sy); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q '001: skipped: phase is green' && [ ! -s "$RSD/pushes" ] && ok "sync skips a phase before pr and says why" || bad "sync phase: rc=$rc $o"
(cd "$S" && python3 "$P/scripts/cw" status set 001 phase=ci >/dev/null); echo '[]' > "$RSD/open"; o=$(sy 001)
echo "$o" | grep -q '001: skipped: no open PR' && [ ! -s "$RSD/pushes" ] && ok "sync skips a ticket with no open PR" || bad "sync no PR: $o"
# a session that finished its build (ci-pass) but was left open holds nothing: sync goes ahead (the pilot stalled on two such PRs)
mksy "$T/sy6b" 0 clean; : > "$RSD/pushes"; (cd "$S" && python3 "$P/scripts/cw" status set 001 phase=ci-pass >/dev/null)
sleep 60 & LIVE=$!; (cd "$S" && python3 "$P/scripts/cw" status set 001 pid=$LIVE >/dev/null); o=$(sy); rc=$?; kill $LIVE; wait $LIVE 2>/dev/null
[ $rc = 0 ] && pushed001 && [ "$(syst phase)" = ci-pass ] && ok "sync merges main into a ci-pass ticket whose finished session is still open" || bad "sync done session: rc=$rc $o"
(cd "$S" && python3 "$P/scripts/cw" status set 001 phase=merged >/dev/null); o=$(cd "$S" && python3 "$P/scripts/cw" status set 001 phase=ci-pass check=pass 2>&1)
[ "$(syst phase)" = merged ] && [ "$(syst check)" = pass ] && echo "$o" | grep -q 'merged' && ok "status set keeps a merged ticket merged and writes the rest" || bad "merged flipped: $(syst phase) $o"
# sim-run 2: a live session idle at the prompt (idle_prompt) or blocked on a limit holds nothing either: its PR stayed behind main
syu() { python3 -c 'import sys,json; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", **json.loads(sys.argv[3]))' "$P/scripts" "$S" "$1"; }
mksy "$T/sy6c" 0 clean; : > "$RSD/pushes"; (cd "$S" && python3 "$P/scripts/cw" status set 001 phase=ci >/dev/null); syu "{\"idle_at\": $(date +%s)}"
sleep 60 & LIVE=$!; (cd "$S" && python3 "$P/scripts/cw" status set 001 pid=$LIVE >/dev/null); o=$(sy); rc=$?; kill $LIVE; wait $LIVE 2>/dev/null
[ $rc = 0 ] && pushed001 && ok "sync merges main into a ticket whose live session is idle at the prompt" || bad "sync idle session: rc=$rc $o"
mksy "$T/sy6d" 0 clean; : > "$RSD/pushes"; (cd "$S" && python3 "$P/scripts/cw" status set 001 phase=ci >/dev/null); syu '{"phase": "blocked-timeout"}'
sleep 60 & LIVE=$!; (cd "$S" && python3 "$P/scripts/cw" status set 001 pid=$LIVE >/dev/null 2>&1); syu "{\"pid\": $LIVE}"; o=$(sy); rc=$?; kill $LIVE; wait $LIVE 2>/dev/null
[ $rc = 0 ] && pushed001 && [ "$(syst phase)" = blocked-timeout ] && ok "sync merges main into a ticket whose live session is blocked on its time limit" || bad "sync limit session: rc=$rc phase=$(syst phase) $o"
# no plugin.json: no version step
mksy "$T/sy7" 0 clean nopj; : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && [ "$(git --git-dir="$S.git" rev-parse ticket/001)" = "$(git -C "$W1" rev-parse HEAD)" ] && [ ! -e "$W1/.claude-plugin/plugin.json" ] && [ "$(git -C "$W1" rev-list --parents -n1 HEAD | wc -w)" = 3 ] && ok "sync in a repo with no plugin.json merges and pushes without a version step" || bad "sync no plugin.json: rc=$rc $o"
# a stacked ticket whose blocker has merged goes to restack: the rebase, the leased push, no merge
mkrs "$T/sy8" 0; echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"; (cd "$S" && python3 "$P/scripts/cw" status set 002 phase=pr >/dev/null)
OLDH=$(git -C "$W2" rev-parse HEAD); o=$(cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" sync 2 2>&1); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD)" = b ] && [ "$(git -C "$W2" rev-list --merges origin/main..HEAD | wc -l)" = 0 ] && grep -q -- '--force-with-lease' "$RSD/pushes" && echo "$o" | grep -q 'cw restack 002' && ok "sync sends a stacked ticket with a merged blocker to restack, not a merge" || bad "sync restack: rc=$rc $o"
# sim-run 2: a restack that sync cannot finish blocks the ticket and tells you; it was retried silently on every poll
mkrs "$T/sy8b" 0; echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"; (cd "$S" && python3 "$P/scripts/cw" status set 002 phase=pr >/dev/null)
git -C "$W2" switch -qc side; echo s > "$W2/s"; git -C "$W2" add s; git -C "$W2" commit -qm side; git -C "$W2" switch -q ticket/002; git -C "$W2" merge -q --no-ff -m "merge side" side; git -C "$W2" push -q origin ticket/002
o=$(cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" sync 2 2>&1); rc=$?
[ $rc != 0 ] && [ "$(python3 -c "import json;print(json.load(open('$S/.git/coding-workflow/state/002.json'))['phase'])")" = blocked-sync ] && echo "$o" | grep -q 'merge commits' && ok "a restack that sync cannot finish sets blocked-sync with restack's reason" || bad "sync restack fail: rc=$rc $o"
# the restack version step: a plugin ticket rebased onto a main with a higher version is set to main's plus one patch
mkrs "$T/sy9" 0; echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"
(cd "$S" && mkdir -p .claude-plugin && printf '{\n  "name": "x",\n  "version": "0.2.20"\n}\n' > .claude-plugin/plugin.json && git add .claude-plugin && git commit -qm "plugin.json" && git push -q origin main && git fetch -q origin)
: > "$RSD/pushes"; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(pjv ticket/002)" = 0.2.21 ] && [ "$(git -C "$W2" log -1 --format=%s)" = "Version 0.2.21" ] && ok "restack sets the version to main's plus one patch before the push" || bad "restack version: rc=$rc v=$(pjv ticket/002) $o"
: > "$RSD/pushes"; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ ! -s "$RSD/pushes" ] && echo "$o" | grep -q 'nothing to do' && ok "restack rerun after the version step is still a no-op" || bad "restack version rerun: rc=$rc $o"
# cw watch records the origin/main tip on each poll and runs sync when it moves; the first poll only records
mksy "$T/sy10" 0 clean; : > "$RSD/pushes"
wo() { (cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" watch --once 2>&1); }
o=$(wo); [ ! -s "$RSD/pushes" ] && ok "cw watch records the origin/main tip at first sight and syncs nothing" || bad "watch first poll: $o"
o=$(wo); [ ! -s "$RSD/pushes" ] && ok "cw watch with an unchanged origin/main tip syncs nothing" || bad "watch unchanged: $o"
MODE=clean syfwd main3; o=$(wo)
[ "$(git --git-dir="$S.git" rev-parse ticket/001)" = "$(git -C "$W1" rev-parse HEAD)" ] && [ "$(wc -l < "$RSD/pushes")" = 1 ] && echo "$o" | grep -q '001: merged origin/main' && ok "cw watch runs sync after the origin/main tip moves and prints its lines" || bad "watch moved: $o"
: > "$RSD/pushes"; o=$(wo); [ ! -s "$RSD/pushes" ] && ok "cw watch syncs once per move of the tip" || bad "watch again: $o"
(cd "$S" && python3 "$P/scripts/cw" status set 001 phase=blocked-sync >/dev/null); o=$(wo); echo "$o" | grep -E '^ 001 ' | grep -q 'BLOCKED-SYNC.*NEEDS YOU' && ok "cw watch shows blocked-sync as NEEDS YOU" || bad "watch blocked-sync row: $o"
# a skipped (live) ticket is asked again at the next poll, and a status query never syncs
mksy "$T/sy11" 0 clean; : > "$RSD/pushes"; wo >/dev/null; MODE=clean syfwd main4
sleep 60 & LIVE=$!; (cd "$S" && python3 "$P/scripts/cw" status set 001 pid=$LIVE >/dev/null)
(cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" status show >/dev/null 2>&1; PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" status 001 >/dev/null 2>&1)
[ ! -s "$RSD/pushes" ] && ok "cw status show and cw status NNN never run sync" || bad "status synced: $(cat "$RSD/pushes")"
o=$(wo); [ ! -s "$RSD/pushes" ] && echo "$o" | grep -q '001: skipped: its session is live' && ok "cw watch shows why a live ticket was skipped" || bad "watch live: $o"
kill $LIVE; wait $LIVE 2>/dev/null; o=$(wo)
[ "$(wc -l < "$RSD/pushes")" = 1 ] && echo "$o" | grep -q '001: merged origin/main' && ok "cw watch syncs the ticket it skipped once its session is gone, with no new move of main" || bad "watch retry: $o"
# edits and unpublished commits are never touched
mksy "$T/sy12" 0 clean; echo l > "$W1/l"; git -C "$W1" add l; git -C "$W1" commit -qm local; OLDY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ ! -s "$RSD/pushes" ] && echo "$o" | grep -q 'differs from origin/ticket/001' && ok "sync skips a branch with unpushed commits and publishes nothing" || bad "sync unpushed: rc=$rc $o"
# main brings plugin.json in after the ticket branched: the version step still applies
mksy "$T/sy13" 0 clean nopj; (cd "$S" && mkdir -p .claude-plugin && printf '{\n  "name": "x",\n  "version": "0.2.30"\n}\n' > .claude-plugin/plugin.json && git add .claude-plugin && git commit -qm "plugin.json" && git push -q origin main)
o=$(sy); rc=$?; [ $rc = 0 ] && [ "$(pjv ticket/001)" = 0.2.31 ] && ok "sync sets the version of a manifest that arrives with the merge" || bad "sync new manifest: rc=$rc v=$(pjv ticket/001) $o"
# a ./check that cannot start does not matter to sync either
mksy "$T/sy14" 0 clean; (cd "$S" && chmod -x check && git commit -qam "check not executable" && git push -q origin main); : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && pushed001 && ok "sync with a check that cannot start still merges and pushes" || bad "sync check launch: rc=$rc phase=$(syst phase) $o"
# a restack that pushed but did not retarget the PR is retried by the next sync
mkrs "$T/sy15" 0; echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"; (cd "$S" && python3 "$P/scripts/cw" status set 002 phase=pr >/dev/null)
o=$(cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" sync 2 2>&1); echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"; : > "$RSD/log"
o=$(cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" sync 2 2>&1); rc=$?
[ $rc = 0 ] && grep -qx 'pr edit 9 --base main' "$RSD/log" && ok "sync sends a restacked ticket whose PR still targets the merged blocker to restack again" || bad "sync retarget retry: rc=$rc $o $(cat "$RSD/log")"
# a failed lookup of the blocker's merged PR defers the ticket: no merge that would make a restack impossible
mkrs "$T/sy16" 0; echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"; (cd "$S" && python3 "$P/scripts/cw" status set 002 phase=pr >/dev/null); touch "$RSD/mergedfail"
OLDH=$(git -C "$W2" rev-parse HEAD); o=$(cd "$S" && PATH="$RSB:$PATH" RSD="$RSD" python3 "$P/scripts/cw" sync 2 2>&1); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'lookup of blocker #001 failed' && [ "$(git -C "$W2" rev-parse HEAD)" = "$OLDH" ] && [ ! -s "$RSD/pushes" ] && ok "sync defers a stacked ticket when the blocker's PR lookup fails" || bad "sync lookup fail: rc=$rc $o"
# a file git ignores that main now tracks: the merge would overwrite it, so sync blocks
mksy "$T/sy17" 0 clean; echo ig >> "$S/.git/info/exclude"; echo mine > "$W1/ig"; (cd "$S" && echo theirs > ig && git add -f ig && git commit -qm "track ig" && git push -q origin main)
OLDY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc != 0 ] && [ "$(cat "$W1/ig")" = mine ] && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ ! -s "$RSD/pushes" ] && [ "$(syst phase)" = blocked-sync ] && echo "$o" | grep -qx 'ig' && ok "sync blocks instead of overwriting an ignored local file that main tracks" || bad "sync ignored clash: rc=$rc $o"
# the same, when main brings the tracked path in by renaming a file
mksy "$T/sy20" 0 clean; echo ig2 >> "$S/.git/info/exclude"; echo mine > "$W1/ig2"; (cd "$S" && git mv f ig2 && git commit -qm "rename f to ig2" && git push -q origin main)
OLDY=$(git -C "$W1" rev-parse HEAD); : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc != 0 ] && [ "$(cat "$W1/ig2")" = mine ] && [ "$(git -C "$W1" rev-parse HEAD)" = "$OLDY" ] && [ ! -s "$RSD/pushes" ] && ok "sync blocks instead of overwriting an ignored file at a path main renamed a file to" || bad "sync rename clash: rc=$rc $o"
# a ticket that reaches pr after main moved is synced at the next poll, with no new move of main
mksy "$T/sy21" 0 clean; (cd "$S" && python3 "$P/scripts/cw" status set 001 phase=review >/dev/null); : > "$RSD/pushes"; wo >/dev/null; MODE=clean syfwd main6; o=$(wo)
[ ! -s "$RSD/pushes" ] && (cd "$S" && python3 "$P/scripts/cw" status set 001 phase=pr >/dev/null); o=$(wo)
[ "$(wc -l < "$RSD/pushes")" = 1 ] && echo "$o" | grep -q '001: merged origin/main' && ok "cw watch syncs a ticket that became eligible after main moved" || bad "watch eligible later: $o"
: > "$RSD/pushes"; o=$(wo); [ ! -s "$RSD/pushes" ] && ok "cw watch does not sync that ticket again" || bad "watch eligible again: $o"
# two syncs of one ticket never run at once; a lock left by a dead process is taken over
mksy "$T/sy18" 0 clean; sleep 60 & LIVE=$!; echo $LIVE > "$S/.git/coding-workflow/state/001.sync.lock"; : > "$RSD/pushes"; o=$(sy); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q 'another sync of this ticket is running' && [ ! -s "$RSD/pushes" ] && ok "sync skips a ticket another sync holds" || bad "sync lock: rc=$rc $o"
kill $LIVE; wait $LIVE 2>/dev/null; o=$(sy); rc=$?
[ $rc = 0 ] && pushed001 && [ ! -e "$S/.git/coding-workflow/state/001.sync.lock" ] && ok "sync takes over a stale lock and removes its own" || bad "sync stale lock: rc=$rc $o"
# restack replays a generated version commit that conflicts with main's newer version
mkrs "$T/sy19" 0 "" pj; echo '[{"number":9,"url":"https://example.test/pull/9","baseRefName":"ticket/001"}]' > "$RSD/open"; : > "$RSD/pushes"; o=$(rs 002); rc=$?
[ $rc = 0 ] && [ "$(pjv ticket/002)" = 0.2.21 ] && [ "$(git -C "$W2" log --format=%s origin/main..HEAD | tr '\n' '|')" = "Version 0.2.21|b|" ] && ok "restack resolves a conflicting generated version commit and sets main's version plus one patch" || bad "restack version conflict: rc=$rc v=$(pjv ticket/002) $o"
# the call has one canonical form, and a sandbox exclusion in the plain, quoted and rtk forms
expect "hook blocks a bare cw sync" 2 pm 'cw sync'
expect "hook blocks a bare cw sync NNN" 2 pm 'cw sync 001'
expect "hook passes the canonical cw sync" 0 pm 'python3 "/x/scripts/cw" sync'
expect "hook passes the canonical cw sync NNN" 0 pm 'python3 "/x/scripts/cw" sync 001'
expect "hook passes the rtk canonical cw sync" 0 pm 'rtk python3 "/x/scripts/cw" sync'
python3 - "$P/templates/settings.json" <<'PY' && ok "settings exclude cw sync in the plain, quoted and rtk forms and keep every deny rule" || bad "settings lack a cw sync exclusion or a deny rule"
import json, sys
c = json.load(open(sys.argv[1]))
for r in ('python3 */scripts/cw sync*', 'python3 "*/scripts/cw" sync*', 'rtk python3 */scripts/cw sync*', 'rtk python3 "*/scripts/cw" sync*'):
    assert r in c["sandbox"]["excludedCommands"], r
for r in ("Bash(gh pr merge:*)", "Bash(git push origin main:*)", "Bash(git push * main)", "Bash(git push * main *)", "Bash(git push * HEAD:main*)",
          "Bash(rtk gh pr merge:*)", "Bash(rtk git push origin main:*)", "Bash(rtk git push * main)", "Bash(rtk git push * main *)", "Bash(rtk git push * HEAD:main*)"):
    assert r in c["permissions"]["deny"], r
PY
# 029: cw ci has one canonical form, and a version-only plugin.json diff is in scope
expect "hook blocks a bare cw ci" 2 pm 'cw ci 001'
expect "hook passes the canonical cw ci" 0 pm 'python3 "/x/scripts/cw" ci 001'
expect "hook passes the canonical cw ci --log" 0 pm 'python3 "/x/scripts/cw" ci 001 --log'
expect "hook passes the rtk canonical cw ci" 0 pm 'rtk python3 "/x/scripts/cw" ci 001'
python3 - "$P/templates/settings.json" <<'PY' && ok "settings exclude cw ci in the plain, quoted and rtk forms and keep every deny rule" || bad "settings lack a cw ci exclusion or a deny rule"
import json, sys
c = json.load(open(sys.argv[1]))
for r in ('python3 */scripts/cw ci *', 'python3 "*/scripts/cw" ci *', 'rtk python3 */scripts/cw ci *', 'rtk python3 "*/scripts/cw" ci *'):
    assert r in c["sandbox"]["excludedCommands"], r
for r in ("Bash(gh pr merge:*)", "Bash(git push origin main:*)", "Bash(git push * main)", "Bash(git push * main *)", "Bash(git push * HEAD:main*)",
          "Bash(rtk gh pr merge:*)", "Bash(rtk git push origin main:*)", "Bash(rtk git push * main)", "Bash(rtk git push * main *)", "Bash(rtk git push * HEAD:main*)"):
    assert r in c["permissions"]["deny"], r
PY
mkdir -p "$T/.claude-plugin"; printf '{\n  "name": "x",\n  "version": "0.2.12"\n}\n' > "$T/.claude-plugin/plugin.json"; git -C "$T" add .claude-plugin; git -C "$T" commit -qm "plugin.json"
printf '# 041: bf\nBlocked by: none\nBuilder: claude\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n- check\n## Must not touch\nx\n## Check\nx\n' > "$T/docs/tickets/041-bf.md"; git -C "$T" add docs; git -C "$T" commit -qm 041
git -C "$T" worktree add -q -b ticket/041 .worktrees/ticket-041 main; W4="$T/.worktrees/ticket-041"
printf '#!/usr/bin/env bash\nexit 0\n' > "$W4/check"; git -C "$W4" commit -qam "stub check"
sed -i 's/0.2.12/0.2.13/' "$W4/.claude-plugin/plugin.json"
expect "stop accepts an uncommitted version-only plugin.json diff outside May edit" 0 sh -c "echo '{\"cwd\":\"$W4\"}' | $H stop"
git -C "$W4" commit -qam "Version 0.2.13"
expect "stop accepts a committed version-only plugin.json diff outside May edit" 0 sh -c "echo '{\"cwd\":\"$W4\"}' | $H stop"
echo '{"name": "x", "version": "0.2.14"}' > "$W4/.claude-plugin/plugin.json"
expect "stop accepts a version-only diff in a one-line manifest" 0 sh -c "echo '{\"cwd\":\"$W4\"}' | $H stop"
echo '{"name": "y", "version": "0.2.14"}' > "$W4/.claude-plugin/plugin.json"
expect "stop rejects another key changed on the version line" 2 sh -c "echo '{\"cwd\":\"$W4\"}' | $H stop"
git -C "$W4" checkout -q -- .claude-plugin/plugin.json
sed -i 's/"name": "x"/"name": "y"/' "$W4/.claude-plugin/plugin.json"
expect "stop rejects a plugin.json edit that changes more than the version" 2 sh -c "echo '{\"cwd\":\"$W4\"}' | $H stop"
# 033: cw hold, the doctor checks for auto-merge and branch protection, cw doctor --fix. The stub gh keeps its state in $HD.
HD=$T/hd; mkdir -p "$HD" "$T/hbin"
cat > "$T/hbin/gh" <<'PY'
#!/usr/bin/env python3
import json, os, sys
D = os.environ["HSTUB"]; a = sys.argv[1:]
open(D + "/log", "a").write(" ".join(a) + "\n")
def rd(n, d):
    try: return json.load(open(f"{D}/{n}"))
    except OSError: return d
def wr(n, v): json.dump(v, open(f"{D}/{n}", "w"))
def opt(k): return a[a.index(k) + 1] if k in a and a.index(k) + 1 < len(a) else None
if a[:2] == ["auth", "status"]: print("Logged in to github.com account t (/h/.config/gh/hosts.yml)")
elif a[:2] == ["label", "list"]: print(json.dumps([{"name": n} for n in rd("labels", [])]))
elif a[:2] == ["label", "create"]: wr("labels", rd("labels", []) + [a[2]])
elif a[:2] == ["pr", "list"]:
    print(json.dumps([p for p in rd("prs", []) if p["headRefName"] == opt("--head") and p["state"] == (opt("--state") or "open").upper()]))
elif a[:2] == ["pr", "edit"]:
    prs = rd("prs", [])
    for p in prs:
        if str(p["number"]) == a[2]:
            names = [x["name"] for x in p["labels"]] + ([opt("--add-label")] if opt("--add-label") else [])
            p["labels"] = [{"name": x} for x in names if x != opt("--remove-label")]
    wr("prs", prs)
elif a[0] == "api":
    path, m = next(x for x in a[1:] if x.startswith("repos/")), opt("-X") or "GET"
    if m == "GET" and path.endswith("/protection"):
        p = rd("prot", None)
        if p is None: print('{"message":"Branch not protected"}'); sys.exit(1)
        print(json.dumps(p))
    elif m == "GET": print(json.dumps(rd("repo", {})))
    elif m == "PUT": wr("put", json.load(sys.stdin))
    elif m == "PATCH": open(D + "/patch", "a").write(" ".join(a) + "\n")
else: sys.exit(1)
PY
chmod +x "$T/hbin/gh"
DH=$T/dh; mkdir -p "$DH/.github/workflows" "$DH/.claude-plugin"; git init -q -b main "$DH"
cp "$P"/.github/workflows/ci.yml "$P"/.github/workflows/check.yml "$P"/.github/workflows/automerge.yml "$DH/.github/workflows/"
echo '{"name":"x","version":"0.1.0"}' > "$DH/.claude-plugin/plugin.json"
hg() { (cd "$DH" && HSTUB="$HD" PATH="$T/hbin:$PATH" python3 "$P/scripts/cw" "$@" 2>&1); }
hdoc() { (cd "$DH" && GIT_CONFIG_GLOBAL="$T/gglobal" CW_PLUGIN_CACHE="$T/none" HSTUB="$HD" PATH="$T/hbin:$PATH" python3 "$P/scripts/cw" doctor "$@" 2>&1); }
hcnt() { grep -c "^$1" "$HD/log" 2>/dev/null; true; }
hlabels() { python3 -c "import json;print(','.join(l['name'] for l in json.load(open('$HD/prs'))[0]['labels']))"; }
pr7() { echo "[{\"number\":7,\"state\":\"OPEN\",\"headRefName\":\"ticket/001\",\"url\":\"https://example.test/pull/7\",\"labels\":[$1]}]" > "$HD/prs"; : > "$HD/log"; }
# cw hold
echo '[]' > "$HD/labels"; pr7 ""; o=$(hg hold 001); rc=$?
[ $rc = 0 ] && [ "$(hlabels)" = hold ] && [ "$(hcnt 'label create hold')" = 1 ] && ok "cw hold adds the hold label and creates it when the repo lacks it" || bad "hold add (rc=$rc): $o $(cat "$HD/log")"
[ -z "$(grep -vE '^(auth status|pr list|label list|label create|pr edit)' "$HD/log")" ] && ok "cw hold changes only the label" || bad "hold calls: $(cat "$HD/log")"
pr7 ""; o=$(hg hold 001); rc=$?
[ $rc = 0 ] && [ "$(hlabels)" = hold ] && [ "$(hcnt 'label create')" = 0 ] && ok "cw hold creates no second label" || bad "hold existing label (rc=$rc): $o"
pr7 '{"name":"hold"}'; o=$(hg hold 001 --off); rc=$?
[ $rc = 0 ] && [ -z "$(hlabels)" ] && ok "cw hold --off removes the label" || bad "hold off (rc=$rc): $o"
pr7 ""; o=$(hg hold 001 --off); rc=$?
[ $rc = 0 ] && [ "$(hcnt 'pr edit')" = 0 ] && ok "cw hold --off with no label is no error and no edit" || bad "hold off no label (rc=$rc): $o"
echo '[]' > "$HD/labels"; echo '[]' > "$HD/prs"; : > "$HD/log"; o=$(hg hold 001); rc=$?
[ $rc != 0 ] && [ "$(hcnt 'label create')" = 0 ] && [ "$(hcnt 'pr edit')" = 0 ] && echo "$o" | grep -q 'no open PR' && ok "cw hold with no open PR exits non-zero and changes nothing" || bad "hold no PR (rc=$rc): $o"
# the call has one canonical form, a sandbox exclusion in the plain, quoted and rtk forms, and the merge deny rules stay
expect "hook blocks a bare cw hold" 2 pm 'cw hold 001'
expect "hook passes the canonical cw hold" 0 pm 'python3 "/x/scripts/cw" hold 001'
expect "hook passes the canonical cw hold --off" 0 pm 'python3 "/x/scripts/cw" hold 001 --off'
expect "hook passes the rtk canonical cw hold" 0 pm 'rtk python3 "/x/scripts/cw" hold 001'
expect "hook still denies a PR merge" 2 pm 'gh pr merge 5 --auto'
expect "hook still denies an rtk PR merge" 2 pm 'rtk gh pr merge 5'
python3 - "$P/templates/settings.json" <<'PY' && ok "settings exclude cw hold in the plain, quoted and rtk forms and keep every deny rule" || bad "settings lack a cw hold exclusion or a deny rule"
import json, sys
c = json.load(open(sys.argv[1]))
for r in ('python3 */scripts/cw hold *', 'python3 "*/scripts/cw" hold *', 'rtk python3 */scripts/cw hold *', 'rtk python3 "*/scripts/cw" hold *'):
    assert r in c["sandbox"]["excludedCommands"], r
for r in ("Bash(gh pr merge:*)", "Bash(git push origin main:*)", "Bash(git push * main)", "Bash(git push * main *)", "Bash(git push * HEAD:main*)",
          "Bash(rtk gh pr merge:*)", "Bash(rtk git push origin main:*)", "Bash(rtk git push * main)", "Bash(rtk git push * main *)", "Bash(rtk git push * HEAD:main*)"):
    assert r in c["permissions"]["deny"], r
PY
# cw doctor: auto-merge and branch protection
ALL='"blockers","checks","fresh-repo","spec-compliance","validate","version"'
repo_json() { echo "{\"allow_auto_merge\":$1,\"permissions\":{\"admin\":${2:-true}}}" > "$HD/repo"; }
prot_json() { echo "{\"required_status_checks\":{\"strict\":$1,\"contexts\":[$2]},\"enforce_admins\":{\"enabled\":${3:-true}},\"allow_force_pushes\":{\"enabled\":false},\"allow_deletions\":{\"enabled\":false}${4:-}}" > "$HD/prot"; }
repo_json false; prot_json true "$ALL"; o=$(hdoc)
echo "$o" | grep -q '^FAIL auto-merge.*cw doctor --fix' && ok "cw doctor fails when the repo does not allow auto-merge and says how to fix it" || bad "doctor auto-merge off: $o"
repo_json true; o=$(hdoc)
echo "$o" | grep -q '^ok   auto-merge' && echo "$o" | grep -q '^ok   branch protection' && ok "cw doctor passes auto-merge and a protection that lists every job and requires up to date" || bad "doctor all ok: $o"
prot_json true '"version","blockers","checks","fresh-repo","validate"'; o=$(hdoc)
echo "$o" | grep -q '^FAIL branch protection.*spec-compliance' && ! echo "$o" | grep -q '^FAIL branch protection.*lack.*blockers' && ok "cw doctor names the missing required check" || bad "doctor missing check: $o"
prot_json false "$ALL"; o=$(hdoc)
echo "$o" | grep -q '^FAIL branch protection.*up to date' && ok "cw doctor fails a protection that does not require up-to-date branches" || bad "doctor strict off: $o"
prot_json true '"spec-compliance","blockers","checks","fresh-repo","validate"'; mv "$DH/.claude-plugin/plugin.json" "$T/pj.bak"; o=$(hdoc)
echo "$o" | grep -q '^ok   branch protection' && ok "cw doctor does not require version in a repo with no plugin.json" || bad "doctor no plugin.json: $o"
mv "$T/pj.bak" "$DH/.claude-plugin/plugin.json"
# cw doctor --fix
jobs_ok() { python3 - "$HD/put" "$1" <<'PY'
import json, sys
p = json.load(open(sys.argv[1])); want = set(sys.argv[2].split(","))
assert {c["context"] for c in p["required_status_checks"]["checks"]} == want, p["required_status_checks"]
assert "contexts" not in p["required_status_checks"]
assert p["required_status_checks"]["strict"] is True and p["enforce_admins"] is True
assert p["allow_force_pushes"] is False and p["allow_deletions"] is False
PY
}
rm -f "$HD/put" "$HD/patch"; : > "$HD/log"; repo_json false; prot_json false '"extra"' false; o=$(hdoc --fix)
[ "$(hcnt 'api -X PUT')" = 1 ] && jobs_ok "extra,blockers,checks,fresh-repo,spec-compliance,validate,version" && ok "cw doctor --fix sends one protection update: the workflow jobs plus the existing checks, strict, admins included" || bad "fix put: $o $(cat "$HD/log")"
[ "$(hcnt 'api -X PATCH')" = 1 ] && grep -q 'allow_auto_merge=true' "$HD/patch" && ok "cw doctor --fix turns on auto-merge" || bad "fix patch: $o"
[ "$(echo "$o" | grep -c '^fixed:')" = 2 ] && echo "$o" | grep -q '^FAIL\|^ok ' && ok "cw doctor --fix prints each change, then the doctor report" || bad "fix output: $o"
rm -f "$HD/put" "$HD/patch"; : > "$HD/log"; repo_json true; prot_json true "$ALL"; o=$(hdoc --fix)
[ ! -e "$HD/put" ] && [ ! -e "$HD/patch" ] && ! echo "$o" | grep -q '^fixed:' && ok "cw doctor --fix changes nothing when everything matches" || bad "fix no-op: $o"
rm -f "$HD/put" "$HD/patch"; repo_json false false; prot_json false '"extra"' false; o=$(hdoc --fix)
[ ! -e "$HD/put" ] && [ ! -e "$HD/patch" ] && echo "$o" | grep -qi 'admin' && ok "cw doctor --fix without admin rights says so and changes nothing" || bad "fix no admin: $o"
rm -f "$HD/put" "$HD/patch"; repo_json true; prot_json true '"extra"' true ',"required_pull_request_reviews":{"required_approving_review_count":1,"dismiss_stale_reviews":true,"require_code_owner_reviews":false,"require_last_push_approval":false},"restrictions":{"users":[{"login":"me"}],"teams":[],"apps":[]}'; o=$(hdoc --fix)
python3 - "$HD/put" <<'PY' && ok "cw doctor --fix keeps the review and push restrictions the branch already has" || bad "fix keeps reviews: $o"
import json, sys
p = json.load(open(sys.argv[1]))
assert p["required_pull_request_reviews"]["required_approving_review_count"] == 1 and p["required_pull_request_reviews"]["dismiss_stale_reviews"] is True
assert p["restrictions"] == {"users": ["me"], "teams": [], "apps": []}, p["restrictions"]
PY
rm -f "$HD/put" "$HD/patch"; repo_json true; echo '{"required_status_checks":{"strict":true,"contexts":["extra"],"checks":[{"context":"extra","app_id":15368}]},"enforce_admins":{"enabled":true},"allow_force_pushes":{"enabled":false},"allow_deletions":{"enabled":false}}' > "$HD/prot"; o=$(hdoc --fix)
python3 - "$HD/put" <<'PY' && ok "cw doctor --fix keeps the app a required check is pinned to" || bad "fix keeps app_id: $o"
import json, sys
c = {x["context"]: x["app_id"] for x in json.load(open(sys.argv[1]))["required_status_checks"]["checks"]}
assert c["extra"] == 15368 and c["version"] == -1, c
PY
rm -f "$HD/put" "$HD/patch" "$HD/prot"; repo_json true; o=$(hdoc --fix)
jobs_ok "blockers,checks,fresh-repo,spec-compliance,validate,version" && ok "cw doctor --fix protects a branch that had no protection" || bad "fix unprotected: $o"
# the automerge workflow, and the jobs doctor reads from the workflows
am=$P/templates/ci/automerge.yml; miss=""
for want in "types: [opened, reopened, synchronize, ready_for_review, labeled, unlabeled, edited]" "startsWith(github.head_ref, 'ticket/')" "github.base_ref == 'main'" "contains(github.event.pull_request.labels.*.name, 'hold')" "gh pr merge --auto --merge" "gh pr merge --disable-auto" "contents: write" "pull-requests: write" "secrets.GITHUB_TOKEN"; do
  grep -qF -- "$want" "$am" || miss="$miss [$want]"
done
[ -z "$miss" ] && ok "automerge.yml arms ticket PRs into main with the merge-commit method, and disarms a held one" || bad "automerge.yml lacks:$miss"
cmp -s "$am" "$P/.github/workflows/automerge.yml" && ok "this repo's automerge.yml is the template's" || bad "automerge.yml differs from the template"
pj() { python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;print(' '.join(L.pr_jobs(open(sys.argv[1]).read())))" "$1"; }
printf 'on: pull_request_target\njobs:\n  a:\n    runs-on: x\n' > "$T/w1.yml"; printf 'on:\n  push:\n  pull_request:\njobs:\n  lint:\n    name: Lint it\n    runs-on: x\n    steps:\n      - name: not a job name\n        run: x\n  test:\n    runs-on: x\n' > "$T/w2.yml"
[ "$(pj "$P/templates/ci/gates.yml")" = "version spec-compliance blockers" ] && [ "$(pj "$P/.github/workflows/ci.yml")" = "version spec-compliance blockers" ] && [ "$(pj "$P/.github/workflows/check.yml")" = "checks fresh-repo validate" ] \
  && [ "$(pj "$P/templates/ci/check.yml")" = check ] && [ "$(pj "$P/templates/ci/automerge.yml")" = "arm disarm" ] && [ -z "$(pj "$T/w1.yml")" ] && [ "$(pj "$T/w2.yml")" = "Lint it test" ] \
  && ok "pr_jobs reads the job names of the pull_request workflows only" || bad "pr_jobs: $(pj "$P/templates/ci/gates.yml") / $(pj "$P/.github/workflows/check.yml") / $(pj "$T/w2.yml")"
# the gates run main's scripts, never the PR's own copy
! grep -nE '(bash|sh|python3?) +(\./)?(\.code|scripts)/check-' "$P/templates/ci/gates.yml" "$P/.github/workflows/ci.yml" >/dev/null \
  && [ "$(grep -c 'bash trusted/' "$P/templates/ci/gates.yml")" = 3 ] && [ "$(grep -c 'bash trusted/scripts/check-' "$P/.github/workflows/ci.yml")" = 3 ] \
  && ok "every gate job runs the check script from the base branch checkout" || bad "a gate job runs the PR's copy of its script"
run_of() { python3 - "$1" "$2" <<'PY'
import re, sys
body = re.search(rf"^  {re.escape(sys.argv[2])}:\n(.*?)(?=^  \S|\Z)", open(sys.argv[1]).read(), re.M | re.S)[1]
print(re.search(r"^\s*- run: (.+)$", body, re.M)[1])
PY
}
GF=$T/gf; git init -q --bare -b main "$GF.git"; git init -q -b main "$GF"; git -C "$GF" config user.email t@t; git -C "$GF" config user.name t; git -C "$GF" remote add origin "$GF.git"
echo 'x = 1' > "$GF/a.py"; (cd "$GF" && python3 "$P/scripts/setup.py" >/dev/null 2>&1)
miss=""; for f in .github/workflows/automerge.yml .github/workflows/gates.yml .github/workflows/check.yml .code/check-version.sh .code/check-spec-compliance.sh .code/check-blockers.sh .code/cwlib.py; do [ -f "$GF/$f" ] || miss="$miss $f"; done
[ -z "$miss" ] && ok "setup.py installs automerge.yml, the gates workflow, the three check scripts and cwlib.py" || bad "setup.py lacks:$miss"
echo '# old' > "$GF/.code/check-version.sh"; o=$(cd "$GF" && python3 "$P/scripts/setup.py" --refresh 2>&1)
echo "$o" | grep -qx 'updated .code/check-version.sh' && cmp -s "$GF/.code/check-version.sh" "$P/scripts/check-version.sh" && ok "setup.py --refresh updates a stale gate script" || bad "refresh gate script: $o"
mkdir -p "$GF/docs/specs"; echo '# gf' > "$GF/docs/specs/gf.md"
printf '# 001: gate\nBlocked by: none\nBuilder: claude\nSpec: docs/specs/gf.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- b.py\n## Must not touch\nx\n## Check\nx\n' > "$GF/docs/tickets/001-gate.md"
git -C "$GF" add -A; git -C "$GF" commit -qm init; git -C "$GF" push -q origin main
git -C "$GF" switch -qc ticket/001; echo 'y = 2' > "$GF/b.py"; git -C "$GF" add b.py; git -C "$GF" commit -qm work
printf '#!/usr/bin/env bash\nexit 0\n' > "$GF/.code/check-spec-compliance.sh"; git -C "$GF" commit -qam "a gate that always passes"; git -C "$GF" push -q origin ticket/001
git -C "$GF" worktree add -q --detach "$GF/trusted" origin/main   # CI checks the base branch out here
gate() { (cd "$GF" && PR_BODY="$1" HEAD_REF=ticket/001 BASE_REF=main bash -c "$(run_of "$P/templates/ci/gates.yml" spec-compliance)" 2>&1); }
o=$(gate ""); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q 'no .Spec compliance' && ok "a PR that makes its own spec-compliance script always pass still fails the spec-compliance job" || bad "tampered gate (rc=$rc): $o"
fp=$(cd "$GF" && python3 -c "import sys,subprocess;sys.path.insert(0,'$P/scripts');import cwlib as L;print(L.fingerprint('.',subprocess.run(['git','merge-base','origin/main','HEAD'],capture_output=True,text=True).stdout.strip(),'HEAD'))")
o=$(gate "Spec compliance: pass $fp"); rc=$?
[ $rc = 0 ] && ok "the spec-compliance job passes the matching line, using main's script" || bad "gate pass (rc=$rc): $o"
o=$(cd "$GF" && BASE_REF=main bash -c "$(run_of "$P/templates/ci/gates.yml" version)" 2>&1); [ $? = 0 ] && ok "the version job passes in a repo with no plugin.json" || bad "version job: $o"
# 028: cw run. A stub tmux logs its arguments and keeps its windows in $TM; gh always fails, so no ticket is merged by a PR.
RN=$T/rn; git init -q -b main "$RN"; git -C "$RN" config user.email t@t; git -C "$RN" config user.name t; mkdir -p "$RN/docs/tickets" "$T/tmbin" "$T/nt"
mk() { printf '# %s: t\nBlocked by: %s\nBuilder: claude\n' "$1" "$2" > "$RN/docs/tickets/$1-t.md"; }
mk 001 none; mk 002 none; mk 003 '#001'; mk 004 '#001, #002'; mk 005 '#090'; mk 006 '#007'; mk 007 '#006'; mk 090 none
git -C "$RN" add -A; git -C "$RN" commit -qm tickets
for b in 001 002 090; do git -C "$RN" switch -qc ticket/$b; echo $b > "$RN/f$b"; git -C "$RN" add "f$b"; git -C "$RN" commit -qm "w$b"; git -C "$RN" switch -q main; done
cat > "$T/tmbin/tmux" <<'PY'
#!/usr/bin/env python3
import os, sys
D = os.environ["TMD"]; a = sys.argv[1:]
open(D + "/log", "a").write(" ".join(a) + "\n")
def wins():
    try: return [l.split(" ", 1) for l in open(D + "/windows").read().splitlines()]
    except OSError: return []
def save(w): open(D + "/windows", "w").write("".join(f"{i} {n}\n" for i, n in w))
def opt(k): return a[a.index(k) + 1]
if a[0] == "has-session": sys.exit(0 if os.path.exists(D + "/session") else 1)
elif a[0] == "new-session": open(D + "/session", "w").close(); save([["@0", "cw"]])
elif a[0] == "list-windows": print("".join(f"{i} {n}\n" for i, n in wins()), end="")
elif a[0] == "new-window": save(wins() + [[f"@{len(wins()) + 1}", opt("-n")]])
elif a[0] == "rename-window": save([[i, a[-1] if i == opt("-t") else n] for i, n in wins()])
elif a[0] == "display-message": print(os.environ.get("TMS", ""))
elif a[0] == "kill-window": save([[i, n] for i, n in wins() if i != opt("-t")])
PY
chmod +x "$T/tmbin/tmux"; ln -sf "$(command -v python3)" "$T/nt/python3"; ln -sf "$(command -v git)" "$T/nt/git"
TM=$T/tm
rr() { rm -rf "$TM" "$RN/.git/coding-workflow/state"; mkdir -p "$TM"; : > "$TM/log"; }   # fresh stub tmux and no ticket state
rn() { (cd "$RN" && TMD="$TM" PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX python3 "$P/scripts/cw" run "$@" 2>&1); }
st() { (cd "$RN" && python3 "$P/scripts/cw" status set "$@" >/dev/null 2>&1); }
nw() { grep -c '^new-window' "$TM/log"; true; }
rr; o=$(rn 099 --once); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q '099' && [ ! -s "$TM/log" ] && ok "cw run refuses an unknown ticket and calls no tmux" || bad "run unknown (rc=$rc): $o"
o=$(rn 006 --once); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q '006' && echo "$o" | grep -q '007' && [ ! -s "$TM/log" ] && ok "cw run refuses a Blocked by cycle and names its tickets" || bad "run cycle (rc=$rc): $o"
o=$(cd "$RN" && PATH="$T/nt" python3 "$P/scripts/cw" run 001 --once 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi 'tmux' && ok "cw run without tmux exits non-zero with an install hint" || bad "run no tmux (rc=$rc): $o"
rr; o=$(rn 001 002 --once); rc=$?
[ $rc = 0 ] && [ "$(nw)" = 2 ] && grep -q '^new-session -d -s cw-rn' "$TM/log" && grep -q '^new-window -d -t cw-rn: -n 001 ' "$TM/log" && grep -q "start 002" "$TM/log" \
  && ok "two ready tickets: one detached session, one new-window each running cw start" || bad "run two ready (rc=$rc, windows $(nw)): $o"
grep -q 'send-keys' "$TM/log" && bad "cw run sent keys into a window" || ok "cw run never sends keys"
grep -q '^[0-9:]* cw run: started 001$' "$RN/.git/coding-workflow/state/run.log" && ok "the loop's lines also go to <state dir>/run.log, with the time" || bad "run.log: $(cat "$RN/.git/coding-workflow/state/run.log" 2>&1)"
# sim-run 2: gh auth status during a GitHub outage: wait it out, and never call a 5xx a missing token
GW=$T/gwbin; mkdir -p "$GW"
printf '#!/bin/sh\nif [ "$1 $2" = "auth status" ]; then c=$(cat "%s/gwc" 2>/dev/null || echo 0); echo $((c+1)) > "%s/gwc"; [ "$c" -ge "${GWN:-2}" ] && exit 0; echo "HTTP 502: Bad Gateway (https://api.github.com/)" >&2; exit 1; fi\necho "[]"\n' "$T" "$T" > "$GW/gh"; chmod +x "$GW/gh"
rm -f "$T/gwc"; o=$(cd "$RN" && CW_GH_WAIT=20 PATH="$GW:$PATH" python3 "$P/scripts/cw" issues 2>&1); rc=$?
[ $rc = 0 ] && [ "$(cat "$T/gwc")" = 3 ] && ok "need_gh waits out a passing GitHub error, then goes on" || bad "need_gh transient (rc=$rc): $o"
rm -f "$T/gwc"; o=$(cd "$RN" && GWN=99 CW_GH_WAIT=1 PATH="$GW:$PATH" python3 "$P/scripts/cw" issues 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi 'unreachable' && ! echo "$o" | grep -q 'insecure-storage' && ok "a GitHub outage is reported as unreachable, not as a missing token" || bad "need_gh outage (rc=$rc): $o"
# sim-run 2: a blocker merged after this checkout last fetched: the fingerprint base must not depend on that fetch
# (a plugin repo's stacked ticket looped on "the review is stale" as other processes fetched between cw review and cw pr)
FB=$T/fb; git init -q --bare -b main "$FB.git"; git clone -q "$FB.git" "$FB" 2>/dev/null; git -C "$FB" config user.email t@t; git -C "$FB" config user.name t
mkdir -p "$FB/docs/tickets"; printf '# 001: a\nBlocked by: none\nBuilder: claude\n' > "$FB/docs/tickets/001-a.md"; printf '# 002: b\nBlocked by: #001\nBuilder: claude\n' > "$FB/docs/tickets/002-b.md"
git -C "$FB" add -A; git -C "$FB" commit -qm t; git -C "$FB" push -q origin HEAD:main 2>/dev/null; git -C "$FB" branch -q -M main; git -C "$FB" fetch -q origin
git -C "$FB" switch -qc ticket/001; echo a > "$FB/a"; git -C "$FB" add a; git -C "$FB" commit -qm a; git -C "$FB" push -q origin ticket/001; git -C "$FB" switch -q main
git -C "$FB" worktree add -q -b ticket/002 "$FB/.worktrees/ticket-002" ticket/001; echo b > "$FB/.worktrees/ticket-002/b"; git -C "$FB/.worktrees/ticket-002" add b; git -C "$FB/.worktrees/ticket-002" commit -qm b
git -C "$FB" switch -q ticket/001; echo a2 >> "$FB/a"; git -C "$FB" commit -qam "a2: the blocker moves on after 002 forked"; git -C "$FB" push -q origin ticket/001; git -C "$FB" switch -q main
git clone -q "$FB.git" "$FB.o"; git -C "$FB.o" -c user.email=o@o -c user.name=o merge -q --no-ff -m "Merge 001" origin/ticket/001; git -C "$FB.o" push -q origin main   # merged on GitHub; $FB has not fetched
mkdir -p "$T/fbbin"; printf '#!/bin/sh\ncase "$*" in *"--head ticket/001"*) echo "[{\\"number\\": 1, \\"state\\": \\"MERGED\\", \\"headRefOid\\": \\"%s\\", \\"baseRefName\\": \\"main\\"}]";; *) echo "[]";; esac\n' "$(git -C "$FB" rev-parse ticket/001)" > "$T/fbbin/gh"; chmod +x "$T/fbbin/gh"
fbb() { PATH="$T/fbbin:$PATH" python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; print(L.fingerprint_base(sys.argv[2], "002"))' "$P/scripts" "$FB/.worktrees/ticket-002"; }
A=$(fbb); git -C "$FB" fetch -q origin; B=$(fbb)
[ -n "$A" ] && [ "$A" = "$B" ] && ok "the fingerprint base of a ticket whose blocker just merged is the same before and after a fetch" || bad "fingerprint base moved with a fetch: $A then $B"
# sim-run 2: cw watch polls gh for open tickets only: a merged one was polled every 30 s forever (the API rate limit)
mkdir -p "$T/wgbin"; printf '#!/bin/sh\necho "$*" >> "%s/wg.log"\necho "[]"\n' "$T" > "$T/wgbin/gh"; chmod +x "$T/wgbin/gh"; : > "$T/wg.log"
(cd "$RN" && python3 "$P/scripts/cw" status set 001 phase=merged merged=true >/dev/null && python3 "$P/scripts/cw" status set 002 phase=pr >/dev/null && python3 "$P/scripts/cw" status set 003 phase=red >/dev/null)
(cd "$RN" && PATH="$T/wgbin:$PATH" python3 "$P/scripts/cw" status show >/dev/null 2>&1)
[ "$(grep -c '^pr list' "$T/wg.log")" = 1 ] && ! grep -q -- '--head' "$T/wg.log" && ok "cw watch polls gh once for a poll, never per ticket (merged and still-building tickets are not looked up)" || bad "watch polls: $(cat "$T/wg.log")"
rm -rf "$RN/.git/coding-workflow/state"
# sim-run 2: one gh call lists every PR for a poll; the per-ticket calls (one per ticket per 30 s) hit the API rate limit
cat > "$T/wgbin/gh" <<PY
#!/usr/bin/env python3
import json, sys
open("$T/wg.log", "a").write(" ".join(sys.argv[1:]) + "\\n")
a = sys.argv[1:]
prs = [{"number": i, "state": "OPEN", "reviewDecision": "", "labels": [], "url": f"u/{i}", "headRefOid": "x", "headRefName": f"ticket/00{i}", "baseRefName": "main"} for i in (2, 3)]
print(json.dumps([p for p in prs if "--head" not in a or p["headRefName"] == a[a.index("--head") + 1]]))
PY
chmod +x "$T/wgbin/gh"; : > "$T/wg.log"
(cd "$RN" && for x in 002 003 004; do python3 "$P/scripts/cw" status set $x phase=pr >/dev/null; done; PATH="$T/wgbin:$PATH" python3 "$P/scripts/cw" status show >/dev/null 2>&1)
[ "$(grep -c '^pr list' "$T/wg.log")" = 1 ] && ! grep -q -- '--head' "$T/wg.log" && [ "$(python3 -c "import json;print(json.load(open('$RN/.git/coding-workflow/state/003.json')).get('pr'))")" = 3 ] \
  && ok "cw watch reads every ticket's PR from one gh call" || bad "watch per-ticket gh calls: $(cat "$T/wg.log")"
rm -rf "$RN/.git/coding-workflow/state"
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; sys.exit(not all(L.transient(x) for x in ("HTTP 403: API rate limit exceeded for user ID 1.", "HTTP 429: Too Many Requests", "You have exceeded a secondary rate limit")))' "$P/scripts" \
  && ok "a GitHub rate limit is a passing error, waited out, not a missing token" || bad "rate limit not transient"
# sim-run 2: a stacked branch with no commit yet points at its blocker's tip; once a merge commit brings that tip into main,
# the stacked ticket is still unmerged (it was counted merged and dropped from the loop)
RM=$T/rnm; git clone -q "$RN" "$RM"; git -C "$RM" config user.email t@t; git -C "$RM" config user.name t
git -C "$RM" branch -q ticket/001 origin/ticket/001; git -C "$RM" branch -q ticket/003 origin/ticket/001   # 003 stacked on 001, no commit
git -C "$RM" merge -q --no-ff -m "Merge 001" ticket/001
o=$(cd "$RM" && PATH="$T/failgh:$PATH" python3 "$P/scripts/cw" run 001 003 --dry-run 2>&1)
echo "$o" | grep -q '^wave 1: 003' && ok "a stacked branch that only points at its merged blocker's tip is not merged" || bad "shared tip counted merged: $o"
# sim-run 2: after a reboot (tmux gone) a new loop resumes a ticket that has a worktree, no live session and no PR yet
rr; mkdir -p "$RN/.worktrees/ticket-001"; st 001 phase=green; o=$(rn 001 --once)
grep -q '^new-window.* -n 001 ' "$TM/log" && echo "$o" | grep -q 'resum' && ok "a new loop resumes a ticket whose build was cut off (worktree, no session, no PR)" || bad "resume: $o $(cat "$TM/log")"
rr; st 001 phase=blocked-review; o=$(rn 001 --once); ! grep -q '^new-window.* -n 001 ' "$TM/log" && ok "a blocked ticket with a worktree is not resumed" || bad "resume blocked: $o"
rr; st 001 phase=green; python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L, os; L.update(sys.argv[2], "001", pid=os.getppid())' "$P/scripts" "$RN"
o=$(rn 001 --once); ! grep -q '^new-window.* -n 001 ' "$TM/log" && ok "a ticket whose session is live elsewhere is not resumed" || bad "resume live: $o"
rmdir "$RN/.worktrees/ticket-001" "$RN/.worktrees" 2>/dev/null
# a session that ends mid-build (its window closes) is started again once; a second end is left for you, with a message
rr; : > "$TM/session"; printf '@0 cw\n' > "$TM/windows"
( for i in $(seq 40); do sleep 0.15; sed -i '/ 001$/d' "$TM/windows"; done ) & KW=$!
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.3 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 9 python3 "$P/scripts/cw" run 001 --no-watch 2>&1); rc=$?; wait $KW
[ $rc = 124 ] && [ "$(grep -c '^new-window.* -n 001 ' "$TM/log")" = 2 ] && echo "$o" | grep -q '001.*ended.*starting it again' && echo "$o" | grep -q '001.*ended again' && echo "$o" | grep -q 'waiting for you: 001 (session ended twice)' \
  && ok "a session that ends before its PR is started again once; a second end waits for you and says so" || bad "session ended (rc=$rc): $(echo "$o" | tr '\n' '|') $(grep new-window "$TM/log")"
# the loop's end is sent to your phone and desktop: counts only
printf '#!/bin/sh\necho "notify-send $*" >> "%s/notes"\n' "$TM" > "$T/tmbin/notify-send"; chmod +x "$T/tmbin/notify-send"
rr; st 001 phase=merged merged=true; o=$(rn 001 --no-watch); grep -qx 'notify-send cw run: 1/1 merged' "$TM/notes" && ok "an ended loop sends 'cw run: N/M merged'" || bad "loop end notify: $(cat "$TM/notes" 2>/dev/null) $o"
rr; o=$(rn 005 --no-watch); grep -qx 'notify-send cw run: 0/1 merged, needs you' "$TM/notes" && ok "a loop that ends with work left says it needs you" || bad "loop stuck notify: $(cat "$TM/notes" 2>/dev/null) $o"
rm -f "$T/tmbin/notify-send"
# sim-run 2: a ticket that waits on you (blocked, with no session left) keeps the loop waiting, said once; it never exits on it
rr; : > "$TM/session"; printf '@0 cw\n' > "$TM/windows"; st 001 phase=ci; st 001 phase=blocked-sync
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.2 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 3 python3 "$P/scripts/cw" run 001 --no-watch 2>&1); rc=$?
[ $rc = 124 ] && [ "$(echo "$o" | grep -c 'waiting for you: 001 (blocked-sync)')" = 1 ] && ok "a loop whose tickets wait on you keeps waiting and says so once" || bad "loop waits on you (rc=$rc): $o"
rr; : > "$TM/session"; printf '@0 cw\n' > "$TM/windows"; st 001 phase=ci; st 001 phase=blocked-sync; st 003 phase=ci-pass
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.2 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 3 python3 "$P/scripts/cw" run 001 003 --no-watch 2>&1); rc=$?
[ $rc = 124 ] && echo "$o" | grep -q 'waiting for you: 001 (blocked-sync)' && ok "a PR stacked on a blocked ticket does not count as moving: the loop says it waits for you" || bad "stacked on blocked (rc=$rc): $o"
# sim-run 2: a watch window whose cw watch ended (back at the shell) or that was closed is started again: nothing synced otherwise
rr; : > "$TM/session"; printf '@0 cw\n@9 watch\n' > "$TM/windows"; st 001 phase=ci; echo 999999999 > "$RN/.git/coding-workflow/state/watch.pid"
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.2 CW_RUN_WATCH_GRACE=0 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 2 python3 "$P/scripts/cw" run 001 2>&1)
grep -q '^kill-window -t @9' "$TM/log" && grep -q '^new-window -d -t cw-rn: -n watch ' "$TM/log" && echo "$o" | grep -q 'cw watch had ended' && ok "an ended cw watch (its pid gone) is replaced by a new window" || bad "watch restart: $o $(cat "$TM/log")"
rr; : > "$TM/session"; printf '@0 cw\n@9 watch\n' > "$TM/windows"; st 001 phase=ci
bash -c 'exec -a cw-watch sleep 30' & WP=$!; echo $WP > "$RN/.git/coding-workflow/state/watch.pid"
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.2 CW_RUN_WATCH_GRACE=0 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 2 python3 "$P/scripts/cw" run 001 2>&1); kill $WP; wait $WP 2>/dev/null
! grep -q '^kill-window' "$TM/log" && ! grep -q '^new-window.*-n watch' "$TM/log" && ok "a running cw watch is left alone (its pane shows sh: tmux cannot tell)" || bad "watch running: $o $(cat "$TM/log")"
# sim-run 2: a blocked ticket waits on you: its window stays, but it frees its --max slot and does not count as moving
rr; st 001 phase=blocked-review; printf '@5 001!\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 001 002 --once --max 1)
grep -q '^new-window.* -n 002 ' "$TM/log" && ok "a blocked ticket frees its --max slot" || bad "blocked holds slot: $o"
rr; st 001 phase=red; python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", waiting="permission_prompt")' "$P/scripts" "$RN"
printf '@5 001!\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 001 002 --once --max 1)
grep -q '^new-window.* -n 002 ' "$TM/log" && ok "a session waiting at a prompt frees its --max slot (it makes no progress while you are away)" || bad "waiting holds slot: $o"
rr; : > "$TM/session"; printf '@0 cw\n@5 001!\n' > "$TM/windows"; st 001 phase=red
sleep 30 & LV=$!; python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", pid=int(sys.argv[3]), waiting="permission_prompt")' "$P/scripts" "$RN" $LV
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.2 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 3 python3 "$P/scripts/cw" run 001 --no-watch 2>&1); kill $LV; wait $LV 2>/dev/null
echo "$o" | grep -q 'waiting for you: 001 (waiting)' && ok "a loop left with only a waiting session says it waits for you" || bad "waiting not reported: $o"
rr; : > "$TM/session"; printf '@0 cw\n@5 001!\n' > "$TM/windows"; st 001 phase=blocked-review
sleep 30 & LV=$!; python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", pid=int(sys.argv[3]))' "$P/scripts" "$RN" $LV
o=$(cd "$RN" && TMD="$TM" CW_RUN_POLL=0.2 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 3 python3 "$P/scripts/cw" run 001 --no-watch 2>&1); kill $LV; wait $LV 2>/dev/null
echo "$o" | grep -q 'waiting for you: 001 (blocked-review)' && ok "a blocked ticket whose session is still open waits on you: the loop says so" || bad "blocked live session moving: $o"
# sim-run: a loop that ends with every ticket merged closes its own cw-run window (no dead window); one that needs you keeps it
rr; st 001 phase=merged merged=true; o=$(cd "$RN" && TMD="$TM" TMUX_PANE=%5 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX python3 "$P/scripts/cw" run 001 --in-session --no-watch 2>&1); rc=$?
[ $rc = 0 ] && grep -q '^kill-window -t %5' "$TM/log" && grep -q '^display-message .*merged' "$TM/log" && ok "an all-merged loop closes its own window and says so" || bad "all-merged loop window (rc=$rc): $(cat "$TM/log") $o"
rr; o=$(cd "$RN" && TMD="$TM" TMUX_PANE=%5 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX python3 "$P/scripts/cw" run 005 --in-session --no-watch 2>&1); rc=$?
[ $rc = 1 ] && ! grep -q '^kill-window' "$TM/log" && ok "a loop that ends with work left keeps its window" || bad "stuck loop window (rc=$rc): $(cat "$TM/log") $o"
rm -rf "$RN/.git/coding-workflow/state"
rr; o=$(rn 001 002 --once --max 1)
[ "$(nw)" = 1 ] && ok "--max 1 with two ready tickets starts one" || bad "run --max 1 started $(nw): $o"
rr; st 001 phase=green; o=$(rn 003 --once)
[ "$(nw)" = 0 ] && echo "$o" | grep -q '#001' && ok "a ticket whose blocker is unmerged before pr waits and the summary names the blocker" || bad "run blocker before pr: $o"
rr; st 001 phase=pr; o=$(rn 003 --once)
[ "$(nw)" = 1 ] && grep -q '^new-window.* -n 003 ' "$TM/log" && ok "a ticket whose one unmerged blocker reached pr is ready" || bad "run blocker at pr: $o"
rr; st 001 phase=pr; st 002 phase=pr; o=$(rn 004 --once)
[ "$(nw)" = 0 ] && echo "$o" | grep -q '#001' && echo "$o" | grep -q '#002' && ok "two unmerged blockers: waits, starts nothing, names both" || bad "run two unmerged blockers: $o"
rr; st 090 phase=green; o=$(rn 005 --once); rc=$?
[ $rc = 1 ] && [ "$(nw)" = 0 ] && echo "$o" | grep -q '#090' && ok "blocked by an unnamed unmerged ticket: waits, names it, exits 1 when nothing can start" || bad "run unnamed blocker (rc=$rc): $o"
rr; st 001 phase=blocked-review; printf '@5 001\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 001 --once)
[ "$(nw)" = 0 ] && grep -q '^rename-window -t @5 001!' "$TM/log" && echo "$o" | grep -q '^cw run: 001 blocked-review; tmux attach -t cw-rn' && ok "a blocked-review ticket's window is renamed 001! and one line is printed" || bad "run blocked rename: $o"
: > "$TM/log"; o=$(rn 001 --once)
[ "$(nw)" = 0 ] && ! grep -q '^rename-window' "$TM/log" && ! echo "$o" | grep -q '^cw run: 001 blocked' && ok "a window already renamed to 001! gets no second rename and no second line" || bad "run blocked twice: $o"
rr; st 001 phase=merged; o=$(rn 001 --once); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q '001.*merged' && ok "every named ticket merged: exit 0 and a summary line" || bad "run all merged (rc=$rc): $o"
rr; printf '@5 001\n' > "$TM/windows"; : > "$TM/session"; mkdir -p "$RN/.git/coding-workflow/state"
echo '{"ticket":"001","phase":"red","last_activity":1}' > "$RN/.git/coding-workflow/state/001.json"; o=$(rn 001 --once)
grep -q '^rename-window -t @5 001!' "$TM/log" && echo "$o" | grep -q '^cw run: 001 stalled; tmux attach' && ok "a stalled ticket's window is renamed 001! and one line is printed" || bad "run stalled: $o"
rr; git -C "$RN" worktree add -q "$RN/.worktrees/ticket-002" ticket/002; o=$(rn 002 --once)
[ "$(nw)" = 0 ] && ok "a ticket that already has a worktree is not started again" || bad "run worktree: $o"
o=$(cd "$RN" && TMD="$TM" PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 20 python3 "$P/scripts/cw" run 002 2>&1); rc=$?
[ $rc = 1 ] && ok "a worktree ticket with no window is not movable: cw run exits 1 without --once" || bad "run worktree loop (rc=$rc): $o"
# cw run keeps PRs up to date: it opens one window running cw watch (which runs cw sync), never two, never with --once
grep -q '^new-window -d -t cw-rn: -n watch .*cw watch' "$TM/log" && ok "cw run opens a watch window running cw watch" || bad "no watch window: $(cat "$TM/log")"
bash -c 'exec -a cw-watch sleep 30' & WP=$!; echo $WP > "$RN/.git/coding-workflow/state/watch.pid"   # the first run's cw watch
: > "$TM/log"; o=$(cd "$RN" && TMD="$TM" PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 20 python3 "$P/scripts/cw" run 002 2>&1); kill $WP; wait $WP 2>/dev/null
! grep -q -- '-n watch' "$TM/log" && ok "a second cw run reuses the watch window" || bad "second watch window: $(cat "$TM/log")"
rr; o=$(cd "$RN" && TMD="$TM" PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 20 python3 "$P/scripts/cw" run 002 --no-watch 2>&1)
! grep -q -- '-n watch' "$TM/log" && ok "--no-watch opens no watch window" || bad "--no-watch: $(cat "$TM/log")"
rr; o=$(rn 001 --once); ! grep -q -- '-n watch' "$TM/log" && ok "--once opens no watch window" || bad "--once watch: $(cat "$TM/log")"
git -C "$RN" worktree remove --force "$RN/.worktrees/ticket-002"
rr; o=$(rn 001 --max ² --once); rc=$?
[ $rc != 0 ] && echo "$o" | grep -q -- '--max' && ! echo "$o" | grep -q Traceback && ok "--max with a non-ASCII digit is refused cleanly" || bad "run --max ² (rc=$rc): $o"
rr; o=$(rn 001 003 004 --dry-run); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q '^wave 1: 001$' && echo "$o" | grep -q '^wave 2: 003$' && [ ! -s "$TM/log" ] && ok "--dry-run prints the waves in order and calls no tmux" || bad "run dry-run (rc=$rc): $o"
# a just-started ticket's branch has no commits of its own: its tip is a main commit, which is not a merge (028 started all six)
mk 011 none; mk 012 '#011'; mk 013 none; git -C "$RN" add -A; git -C "$RN" commit -qm 'tickets 011-013'; git -C "$RN" branch ticket/011
rr; st 011 phase=red; printf '@5 011\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 011 012 --once)
[ "$(nw)" = 0 ] && echo "$o" | grep -q '#011' && ! echo "$o" | grep -q '^011  merged' && ok "a fresh branch with no commits is not merged: its dependent waits" || bad "fresh branch read as merged: $o"
rr; st 011 phase=red; printf '@5 011\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 011 013 --once --max 1)
[ "$(nw)" = 0 ] && ok "--max counts a just-started ticket's window" || bad "--max ignored a fresh ticket: started $(nw): $o"
git -C "$RN" switch -q ticket/011; echo x > "$RN/f011"; git -C "$RN" add f011; git -C "$RN" commit -qm w011; git -C "$RN" switch -q main
git -C "$RN" merge -q --no-ff -m 'Merge ticket/011' ticket/011; rr; o=$(rn 012 --once)
[ "$(nw)" = 1 ] && grep -q '^new-window.* -n 012 ' "$TM/log" && ok "a blocker merged with a merge commit counts as merged, gh or not" || bad "merge commit not seen: $o"
git -C "$RN" reset -q --hard HEAD~1; git -C "$RN" branch -q -D ticket/011
# a window whose cw start fails stays open and is marked; cw run stops counting it and starts the next ticket
rr; o=$(rn 001 --once); grep -q 'runfail' "$TM/log" && grep -q 'read _' "$TM/log" && ok "a ticket window keeps a failed cw start on screen and records its exit code" || bad "window command: $(cat "$TM/log")"
echo 1 > "$RN/.git/coding-workflow/state/001.runfail"; : > "$TM/log"; o=$(rn 001 002 --once --max 1)
grep -q '^rename-window -t @[0-9]* 001!' "$TM/log" && echo "$o" | grep -q '^cw run: 001 start-failed' && [ "$(nw)" = 1 ] && grep -q '^new-window.* -n 002 ' "$TM/log" && echo "$o" | grep -q '^001  start failed' \
  && ok "a failed start is marked 001!, frees its --max slot and shows in the summary" || bad "failed start: $o $(cat "$TM/log")"
# sim-run: a failed start is started again once by the loop itself (most failures pass: a fetch, the network); a second one stays for you
RF1=$RN/.git/coding-workflow/state/001.runfail; : > "$TM/log"; touch -d '-2 min' "$RF1"; o=$(rn 001 --once)
grep -q '^kill-window -t @' "$TM/log" && grep -q '^new-window.* -n 001 ' "$TM/log" && [ ! -e "$RF1" ] && echo "$o" | grep -q '001.*starting it again' && ok "a failed start is closed and started again once, after a pause" || bad "failed start retry: $o $(cat "$TM/log")"
echo 1 > "$RF1"; touch -d '-2 min' "$RF1"; : > "$TM/log"; o=$(rn 001 --once)
! grep -q '^kill-window' "$TM/log" && ! grep -q '^new-window.* -n 001 ' "$TM/log" && [ -e "$RF1" ] && ok "a second failed start of the same ticket stays on screen for you" || bad "second failed start: $o $(cat "$TM/log")"
rr; o=$(rn 001 --once); [ ! -e "$RN/.git/coding-workflow/state/001.runfail" ] && [ "$(nw)" = 1 ] && ok "a failed start whose window is gone is started again by the next cw run" || bad "stale runfail kept: $o"
rr; o=$(rn 001 --once --cross-vendor-review); grep -q 'start 001 --cross-vendor-review' "$TM/log" && ok "cw run --cross-vendor-review passes the flag to cw start" || bad "run flag: $(cat "$TM/log")"
# two loops never run at once
rr; mkdir -p "$RN/.git/coding-workflow/state"; python3 -c 'import fcntl,sys,time; f=open(sys.argv[1],"w"); fcntl.flock(f,fcntl.LOCK_EX); open(sys.argv[2],"w").close(); time.sleep(8)' "$RN/.git/coding-workflow/state/run.lock" "$T/locked" & LP=$!
for _ in $(seq 50); do [ -e "$T/locked" ] && break; sleep 0.1; done; o=$(rn 001 --once); rc=$?; kill $LP 2>/dev/null; wait $LP 2>/dev/null; rm -f "$T/locked"
[ $rc = 0 ] && echo "$o" | grep -q 'already running for this repo; added 001' && [ "$(nw)" = 0 ] && grep -qx 001 "$RN/.git/coding-workflow/state/run.add" \
  && ok "a second cw run while one runs starts nothing itself and hands its tickets to the running loop" || bad "second loop (rc=$rc): $o"
# the running loop picks them up on its next pass (the pilot: cw run 004 005 while 001-003 ran)
rr; (cd "$RN" && TMD="$TM" CW_RUN_POLL=1 PYTHONUNBUFFERED=1 PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX timeout 60 python3 "$P/scripts/cw" run 001 --no-watch > "$T/loop.out" 2>&1) & LP=$!
for _ in $(seq 150); do grep -q '^new-window.* -n 001 ' "$TM/log" 2>/dev/null && break; sleep 0.2; done; o=$(rn 002 --once)   # the loop holds the lock once it opened 001
for _ in $(seq 150); do grep -q '^new-window.* -n 002 ' "$TM/log" && grep -q 'cw run: added 002' "$T/loop.out" && break; sleep 0.2; done; kill $LP 2>/dev/null; wait $LP 2>/dev/null
grep -q '^new-window.* -n 002 ' "$TM/log" && grep -q 'cw run: added 002' "$T/loop.out" && ok "the running loop starts tickets a later cw run added" || bad "added ticket not started: $o $(cat "$T/loop.out")"
# inside tmux: the windows open in your session, and no cw-<repo> session is made
rr; o=$(cd "$RN" && TMD="$TM" TMS=mine TMUX=/tmp/x,1,0 PATH="$T/tmbin:$T/failgh:$PATH" python3 "$P/scripts/cw" run 001 --once 2>&1)
grep -q '^new-window -d -t mine: -n 001 ' "$TM/log" && ! grep -q '^new-session' "$TM/log" && ok "inside tmux, cw run opens ticket windows in the current session" || bad "inside tmux: $(cat "$TM/log") $o"
# from a terminal outside tmux: the loop goes into the session's cw-run window and cw attaches you
rr; o=$(cd "$RN" && TMD="$TM" PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX python3 -c 'import pty,sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' python3 "$P/scripts/cw" run 001 2>&1)
grep -q '^new-session -d -s cw-rn -n cw-run .*run 001 --max 3 --in-session' "$TM/log" && grep -q '^attach -t cw-rn' "$TM/log" && [ "$(nw)" = 0 ] \
  && ok "from a terminal, cw run puts its loop in the session and attaches" || bad "attach: $(cat "$TM/log") $o"
rr; printf '@0 cw\n@7 cw-run\n' > "$TM/windows"; : > "$TM/session"; o=$(cd "$RN" && TMD="$TM" PATH="$T/tmbin:$T/failgh:$PATH" env -u TMUX python3 -c 'import pty,sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' python3 "$P/scripts/cw" run 001 2>&1)
grep -q '^kill-window -t @7' "$TM/log" && grep -q '^new-window -t cw-rn: -n cw-run ' "$TM/log" && ok "an ended loop's cw-run window is closed before the new loop opens its own" || bad "dead cw-run kept: $(cat "$TM/log")"
# cw start and sync fetch while other tickets fetch: a held ref lock is waited out, not a failed start (pilot: 005 start-failed)
FR=$T/fr; git init -q --bare "$FR.git"; git init -q -b main "$FR"; git -C "$FR" config user.email t@t; git -C "$FR" config user.name t; git -C "$FR" remote add origin "$FR.git"
git -C "$FR" commit -q --allow-empty -m a; git -C "$FR" push -q origin main; git -C "$FR" commit -q --allow-empty -m b; git -C "$FR" push -q origin HEAD:refs/heads/main; git -C "$FR" update-ref refs/remotes/origin/main HEAD~1
touch "$FR/.git/refs/remotes/origin/main.lock"; (sleep 1.5; rm -f "$FR/.git/refs/remotes/origin/main.lock") &
o=$(python3 -c "import sys;sys.path.insert(0,'$P/scripts');import cwlib as L;r=L.fetch('$FR');print(r.returncode, r.stderr)" 2>&1); wait
[ "${o%% *}" = 0 ] && [ "$(git -C "$FR" rev-parse origin/main)" = "$(git -C "$FR" rev-parse HEAD)" ] && ok "a fetch that meets another fetch's ref lock retries and succeeds" || bad "fetch lock: $o"
# 035: per-ticket time limit and token budget
mkdir -p "$T/ltr/docs/specs"; : > "$T/ltr/docs/specs/demo.md"
lt35() { printf '# %s: t\nBlocked by: none\nBuilder: claude\n%b\nSpec: docs/specs/demo.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' "$1" "$2" > "$LT/$1-x.md"; }
rm -f "$LT"/*; lt35 018 "Timeout: 90\nBudget: 3M"
python3 "$P/scripts/lint-tickets.py" "$LT" && ok "lint accepts Timeout: 90 and Budget: 3M" || bad "lint rejected valid limits"
for bad_line in 'Timeout: 300' 'Timeout: 0' 'Budget: 300M' 'Budget: 99k' 'Budget: abc'; do
  rm -f "$LT"/*; lt35 019 "$bad_line"
  o=$(python3 "$P/scripts/lint-tickets.py" "$LT" 2>&1); [ $? -ne 0 ] && echo "$o" | grep -q '019-x.md' && echo "$o" | grep -q "${bad_line#*: }" && ok "lint rejects $bad_line naming file and value" || bad "lint $bad_line: $o"
done
rm -f "$LT"/*
python3 - "$P" <<'PY' && ok "lint and cwlib read limits the same way" || bad "limit parsers differ"
import sys
sys.path.insert(0, sys.argv[1] + "/scripts")
import cwlib as L
src = open(sys.argv[1] + "/scripts/lint-tickets.py").read().split("\nbad = 0\n")[0]
sys.argv = [sys.argv[0], sys.argv[1] + "/scripts"]
ns = {}; exec(src, ns)
assert ns["LIMITS"] == L.LIMITS
for name in L.LIMITS:
    for v in ("1", "90", "240", "241", "0", "100k", "800k", "1.5M", "20M", "21M", "100000", "3m", "1.5", "abc", ""):
        assert ns["limit_value"](name, v) == L.limit_value(name, v), (name, v)
assert L.limit_value("Budget", "800k") == 800000 and L.limit_value("Budget", "3000000") == 3000000
PY
LM="$T/lm"; mkdir -p "$LM/docs/tickets" "$LM/src"; git init -q -b main "$LM"; git -C "$LM" config user.email t@t; git -C "$LM" config user.name t
lmt() { printf '# %s: t\nBlocked by: none\nBuilder: claude\n%b## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' "$1" "$2" > "$LM/docs/tickets/$1-t.md"; }
lmt 001 'Timeout: 90\nBudget: 3M\n'; lmt 002 ''; lmt 003 'Timeout: 300\n'; git -C "$LM" add -A; git -C "$LM" commit -qm tickets
lms() { (cd "$LM" && PATH="$T/bin:$PATH" python3 "$P/scripts/cw" start "$@" 2>&1); }
LS="$LM/.git/coding-workflow/state"; LW="$LM/.worktrees/ticket-001"
lmg() { python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])).get(sys.argv[2])))' "$LS/$1.json" "$2"; }
lmset() { python3 -c 'import json,sys; f=sys.argv[1]; s=json.load(open(f)); s.update(json.loads(sys.argv[2])); json.dump(s,open(f,"w"))' "$LS/$1.json" "$2"; }
o=$(lms 001); [ "$(lmg 001 timeout)" = 90 ] && [ "$(lmg 001 budget)" = 3000000 ] && [ "$(lmg 001 limit_start)" -gt 0 ] && ok "cw start records the limits and the start time" || bad "start limits: $o"
o=$(lms 003); [ $? -ne 0 ] && echo "$o" | grep -q 300 && ok "cw start refuses a Timeout out of range" || bad "start bad timeout: $o"
lms 002 >/dev/null
lmh() { printf '{"cwd":"%s","transcript_path":"%s","tool_name":"%s","tool_input":%s}' "$LW" "$LM/tr.jsonl" "$1" "$2" | $H limit; }   # $1 = tool name
lmb() { lmh Bash "{\"command\":$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")}"; }
usage() { printf '{"message":{"id":"%s","usage":{"input_tokens":%s}}}\n' "$1" "$2" >> "$LM/tr.jsonl"; }
: > "$LM/tr.jsonl"; usage m1 1000
expect "under both limits: no denial" 0 lmb ls
[ "$(lmg 001 phase)" = '"queued"' ] && ok "under both limits: phase unchanged" || bad "phase: $(lmg 001 phase)"
usage m2 4000000
expect "usage is checked at most once a minute" 0 lmb ls
lmset 001 '{"usage_at":0}'
o=$(lmb ls 2>&1); rc=$?; [ $rc = 2 ] && echo "$o" | grep -q "001.stop.md" && [ "$(lmg 001 phase)" = '"blocked-budget"' ] && ok "past the budget: blocked-budget, denied, told to write the summary" || bad "budget (rc=$rc): $o"
o=$(lms 001); [ $? -ne 0 ] && echo "$o" | grep -q -- '--extend' && [ "$(lmg 001 phase)" = '"blocked-budget"' ] && ok "cw start refuses a blocked ticket without --extend and leaves it" || bad "start blocked: $o"
o=$(lms 001 --extend abc); [ $? -ne 0 ] && [ "$(lmg 001 phase)" = '"blocked-budget"' ] && ok "cw start refuses a bad --extend value" || bad "extend abc: $o"
o=$(lms 001 --extend 1M | grep ARGS)
[ "$o" = "ARGS: --model sonnet --effort medium --advisor opus /code:build 001" ] && [ "$(lmg 001 phase)" = '"queued"' ] && [ "$(lmg 001 budget)" = 5001000 ] && lmg 001 transcripts | grep -q tr.jsonl && ok "--extend raises the budget above the tokens used, keeps the transcripts and resumes" || bad "extend budget: '$o' $(cat "$LS/001.json")"
expect "resumed ticket runs again" 0 lmb ls
o=$(lms 001 --extend 1M); [ $? -ne 0 ] && ok "--extend on a ticket that is not blocked is refused" || bad "extend unblocked: $o"
lms 001 >/dev/null; [ "$(lmg 001 budget)" = 3000000 ] && [ "$(lmg 001 transcripts)" = '[]' ] && ok "a fresh cw start takes the ticket's limits again" || bad "fresh: $(cat "$LS/001.json")"
: > "$LM/tr.jsonl"; lmset 001 '{"limit_start":1,"phase":"green"}'
o=$(lmb ls 2>&1); rc=$?; [ $rc = 2 ] && [ "$(lmg 001 phase)" = '"blocked-timeout"' ] && ok "a hook call past the timeout sets blocked-timeout and denies" || bad "timeout (rc=$rc): $o"
expect "the next edit is denied" 2 lmh Write "{\"file_path\":\"$LW/src/a.py\"}"
expect "the next read is denied" 2 lmh Read "{\"file_path\":\"$LW/src/a.py\"}"
expect "the canonical cw review is denied" 2 lmb "python3 \"$P/scripts/cw\" review 001"
expect "writing the summary is allowed" 0 lmh Write "{\"file_path\":\"$LS/001.stop.md\"}"
expect "reading the summary is allowed" 0 lmh Read "{\"file_path\":\"$LS/001.stop.md\"}"
for tool in Agent Grep Glob WebFetch mcp__x__y; do expect "a $tool call past the limit is denied" 2 lmh "$tool" '{}'; done
expect "the scope guard lets the summary be written" 0 sh -c "echo '$(j "$LW" "$LS/001.stop.md")' | $H pre-edit"
python3 - "$P/hooks/hooks.json" <<'PY' && ok "one PreToolUse hook runs the limit check for every tool" || bad "hooks.json lacks the catch-all limit hook"
import json, sys
pre = json.load(open(sys.argv[1]))["hooks"]["PreToolUse"]
assert [h["matcher"] for h in pre if any(x["command"].endswith('hook.py" limit') for x in h["hooks"])] == ["*"]
PY
expect "cw status is allowed" 0 lmb "python3 \"$P/scripts/cw\" status 001"
expect "bare cw status is allowed" 0 lmb "cw status 001"
expect "a command chained after cw status is denied" 2 lmb "cw status 001 && ls"
for kv in phase=green timeout=999 budget=999999999 limit_start=9999999999 usage_at=9999999999; do
  o=$(cd "$LM" && python3 "$P/scripts/cw" status set 001 $kv 2>&1); [ $? -ne 0 ] && [ "$(lmg 001 phase)" = '"blocked-timeout"' ] && ok "a blocked session cannot lift its limit with $kv" || bad "status set $kv: $o"
done
echo y > "$LW/stray.txt"
expect "stop lets a blocked session stop" 0 sh -c "echo '{\"cwd\":\"$LW\"}' | $H stop"
rm "$LW/stray.txt"
lmset 001 '{"phase":"green"}'
o=$(echo "{\"cwd\":\"$LW\"}" | $H stop 2>&1); rc=$?; [ $rc = 2 ] && echo "$o" | grep -q '001.stop.md' && [ "$(lmg 001 phase)" = '"blocked-timeout"' ] && ok "stop past the timeout asks for the summary" || bad "stop timeout (rc=$rc): $o"
expect "the second stop goes through" 0 sh -c "echo '{\"cwd\":\"$LW\"}' | $H stop"
lmset 001 '{"phase":"ci-pass"}'
expect "a finished ticket stops" 0 sh -c "echo '{\"cwd\":\"$LW\"}' | $H stop"
[ "$(lmg 001 phase)" = '"ci-pass"' ] && ok "a finished ticket is not turned into blocked-timeout at stop" || bad "ci-pass phase: $(lmg 001 phase)"
for ph in pr ci; do
  lmset 001 "{\"phase\":\"$ph\"}"
  o=$(echo "{\"cwd\":\"$LW\"}" | $H stop 2>&1); rc=$?; [ $rc = 2 ] && [ "$(lmg 001 phase)" = '"blocked-timeout"' ] && [ "$(lmg 001 blocked_from)" = "\"$ph\"" ] && ok "stop past the limit at $ph blocks too, and remembers $ph" || bad "stop at $ph (rc=$rc phase=$(lmg 001 phase)): $o"
done
lmset 001 '{"phase":"green"}'
expect "cw status as the first call past the limit is allowed" 0 lmb "cw status 001"
[ "$(lmg 001 phase)" = '"green"' ] && ok "an allowed call records no block, so the summary is still asked for" || bad "status recorded: $(lmg 001 phase)"
o=$(lmb ls 2>&1); [ $? = 2 ] && echo "$o" | grep -q '001.stop.md' && ok "the first denied call asks for the summary" || bad "first deny: $o"
: > "$LM/tr.jsonl"; usage m9 4000000
lmset 001 "{\"phase\":\"green\",\"limit_start\":$(date +%s),\"usage\":{\"input\":1},\"usage_at\":$(date +%s),\"transcripts\":[\"$LM/tr.jsonl\"]}"
o=$(echo "{\"cwd\":\"$LW\"}" | $H stop 2>&1); rc=$?; [ $rc = 2 ] && [ "$(lmg 001 phase)" = '"blocked-budget"' ] && ok "stop counts usage again, so an overrun in the last minute is caught" || bad "stop stale usage (rc=$rc phase=$(lmg 001 phase)): $o"
lmset 001 '{"phase":"blocked-timeout","blocked_from":"ci-pass"}'
o=$(lms 001 --extend 30 | grep ARGS); echo "$o" | grep -q -- '--resume-ci' && ok "a ticket blocked after ci-pass resumes at step 8" || bad "extend ci-pass: '$o'"
# cw watch: the gh poll must not write back the phase it read before a hook blocked the ticket
mkdir -p "$T/racebin"; cat > "$T/racebin/gh" <<SH
#!/bin/sh
case "\$*" in *'pr list'*)   # the one list call of the poll (every PR, or ticket/001's)
  python3 -c 'import json; f="$LS/001.json"; s=json.load(open(f)); s.update(phase="blocked-timeout", blocked_from="ci"); json.dump(s,open(f,"w"))'
  echo '[{"number":9,"state":"OPEN","labels":[],"headRefName":"ticket/001"}]' ;;
*) echo '[]' ;;
esac
SH
chmod +x "$T/racebin/gh"; lmset 001 '{"phase":"ci"}'
(cd "$LM" && PATH="$T/racebin:$PATH" python3 "$P/scripts/cw" watch --once >/dev/null 2>&1)
[ "$(lmg 001 phase)" = '"blocked-timeout"' ] && [ "$(lmg 001 pr)" = 9 ] && ok "cw watch keeps a block set while it polled gh" || bad "watch race: $(lmg 001 phase)"
# cw sync and cw run treat a ticket blocked on a limit after its PR as a PR ticket
mksy "$T/sy35" 0 clean; : > "$RSD/pushes"
python3 -c 'import json,sys; f=sys.argv[1]; s=json.load(open(f)); s.update(phase="blocked-timeout", blocked_from="ci"); json.dump(s,open(f,"w"))' "$S/.git/coding-workflow/state/001.json"
o=$(sy); rc=$?
[ $rc = 0 ] && pushed001 && [ "$(syst phase)" = blocked-timeout ] && ok "sync still handles a ticket blocked on a limit after its PR, and keeps the block" || bad "sync blocked: rc=$rc $o"
rr; mkdir -p "$RN/.git/coding-workflow/state"; echo '{"ticket":"001","phase":"blocked-budget","blocked_from":"pr"}' > "$RN/.git/coding-workflow/state/001.json"; o=$(rn 003 --once)
[ "$(nw)" = 1 ] && ok "a blocker blocked on a limit after its PR still unblocks the next wave" || bad "run blocked blocker: $o"
# a later block (here a sync conflict) never replaces a limit block, or cw start would resume without --extend
mksy "$T/sy35b" 0 real
python3 -c 'import json,sys; f=sys.argv[1]; s=json.load(open(f)); s.update(phase="blocked-timeout", blocked_from="ci"); json.dump(s,open(f,"w"))' "$S/.git/coding-workflow/state/001.json"
o=$(sy)
[ "$(syst phase)" = blocked-timeout ] && [ "$(syst blocked_from)" = ci ] && echo "$o" | grep -q -- 'cw start 001 --extend' && ok "a sync conflict keeps the limit block and names --extend" || bad "sync over limit block: $(syst phase) $o"
python3 - "$P" "$LM" <<'PY' && ok "parallel state writes of one ticket lose nothing" || bad "state writes are not locked"
import subprocess, sys
sys.path.insert(0, sys.argv[1] + "/scripts")
import cwlib as L
code = "import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L\nfor i in range(30): L.update(sys.argv[2], '009', **{sys.argv[3] + str(i): i})"
ps = [subprocess.Popen([sys.executable, "-c", code, sys.argv[1] + "/scripts", sys.argv[2], f"w{w}_"], stderr=subprocess.DEVNULL) for w in range(8)]
assert [p.wait() for p in ps] == [0] * 8
assert len(L.load(sys.argv[2], "009")) == 8 * 30 + 1
PY
rm -f "$LS/009.json"
lmset 001 '{"phase":"blocked-timeout","blocked_from":"ci"}'
o=$(lms 001 --extend 30 | grep ARGS); [ "$o" = "ARGS: --model sonnet --effort medium --advisor opus /code:build 001 --resume-ci" ] && [ "$(lmg 001 timeout)" = 30 ] && [ "$(lmg 001 phase)" = '"ci"' ] && ok "--extend of a ticket blocked at ci resumes step 8 with the new minutes" || bad "extend ci: '$o'"
lmset 001 '{"phase":"blocked-timeout","blocked_from":"pr"}'
o=$(lms 001 --extend 30 | grep ARGS); echo "$o" | grep -q -- '--resume-ci' && [ "$(lmg 001 phase)" = '"ci"' ] && ok "a ticket blocked at pr resumes at step 8" || bad "extend pr: '$o'"
lmset 001 '{"phase":"blocked-timeout","blocked_from":"ci","spec_verdict":"fail"}'
o=$(lms 001 --extend 30 | grep ARGS); echo "$o" | grep -q '/code:build 001' && ! echo "$o" | grep -q -- '--resume-ci' && ok "a review that failed on a blocked ticket is fixed by a build, not skipped" || bad "extend spec fail: '$o'"
lmset 001 '{"spec_verdict":"pass"}'
python3 - "$P" "$LM" <<'PY' && ok "a later phase moves the resume point of a limit block only to a PR phase" || bad "later phase over a limit block"
import sys
sys.path.insert(0, sys.argv[1] + "/scripts")
import cwlib as L
d = sys.argv[2]
def state(**kw):
    L.update(d, "009", **kw)
    s = L.load(d, "009")
    return s.get("phase"), s.get("blocked_from")
L.update(d, "009", phase="ci")
assert state(phase="blocked-timeout") == ("blocked-timeout", "ci")
for later in ("blocked-sync", "blocked-rebase", "blocked-ci", "fixing", "blocked-budget"):
    assert state(phase=later) == ("blocked-timeout", "ci"), later
assert state(phase="ci-pass") == ("blocked-timeout", "ci-pass")
assert state(phase="merged")[0] == "merged"
PY
rm -f "$LS/009.json"
python3 - "$P" "$LM" <<'PY' && ok "a phase written during the usage recount is the one a limit block remembers" || bad "stale blocked_from"
import sys
sys.path.insert(0, sys.argv[1] + "/scripts")
import cwlib as L
d = sys.argv[2]
L.update(d, "009", phase="ci", budget=100, transcripts=[])
def slow_count(state):
    L.update(d, "009", phase="ci-pass")
    return {"input": 500}
L.usage_total = slow_count
assert L.limit_hit(d, "009") == "blocked-budget"
assert L.load(d, "009")["blocked_from"] == "ci-pass"
PY
rm -f "$LS/009.json"
LW="$LM/.worktrees/ticket-002"; lmset 002 '{"limit_start":1}'
expect "a ticket with no limits is never denied" 0 lmb ls
[ "$(lmg 002 phase)" = '"queued"' ] && ok "no limits: phase unchanged" || bad "no limits phase: $(lmg 002 phase)"
# 034: cw codex. A stub node answers the companion's task, status, result and cancel. CX is the job's status, CX_FAIL fails the launch, CX_CANCEL_FAIL the cancel.
CR="$T/cx"; CW1="$CR/.worktrees/ticket-001"; CXS="$CR/.git/coding-workflow/state"
git init -qb main "$CR"; git -C "$CR" config user.email t@t; git -C "$CR" config user.name t; mkdir -p "$CR/docs/tickets"
printf '# 001: cx\nBuilder: codex\n## Delivers\n- the CX-TICKET-BODY\n' > "$CR/docs/tickets/001-cx.md"
printf '# 002: cl\nBuilder: claude\n' > "$CR/docs/tickets/002-cl.md"
git -C "$CR" add -A; git -C "$CR" commit -qm t
git -C "$CR" worktree add -q "$CW1" -b ticket/001; git -C "$CR" worktree add -q "$CR/.worktrees/ticket-002" -b ticket/002
CXH="$T/cxhome"; CXC="$CXH/.claude/plugins/cache/openai-codex/codex/1.0.0/scripts/codex-companion.mjs"; mkdir -p "$(dirname "$CXC")" "$T/cxbin"; : > "$CXC"
cat > "$T/cxbin/node" <<'PY'
#!/usr/bin/env python3
import json, os, sys
cmd, a = sys.argv[2], sys.argv[3:]
open(os.environ["CXLOG"], "a").write(json.dumps({"cwd": os.getcwd(), "cmd": cmd, "args": a}) + "\n")
st = os.environ.get("CX", "completed")
if cmd == "task":
    if os.environ.get("CX_FAIL"): sys.exit("stub: codex is not signed in")
    print(json.dumps({"jobId": "task-abc", "status": "queued"}))
elif cmd == "status" and a[0] == "task-old" and os.environ.get("CX_OLD"): sys.exit(os.environ["CX_OLD"])
elif cmd == "status": print(json.dumps({"job": {"id": a[0], "status": st}, "waitTimedOut": st == "running"}))
elif cmd == "result": print(json.dumps({"job": {"id": a[0], "status": st}, "storedJob": {"result": {"rawOutput": "REPORT line 1\n  REPORT line 2\n"} if st == "completed" else None,
                                        "errorMessage": "stub: boom" if st == "failed" else None}}))
elif cmd == "cancel":
    if os.environ.get("CX_CANCEL_FAIL"): sys.exit("stub: cancel failed")
    print("{}")
PY
chmod +x "$T/cxbin/node"
cxs() { (cd "$CR" && python3 "$P/scripts/cw" status set "$@" >/dev/null); }
cxv() { python3 -c "import json;print(json.load(open('$CXS/$1.json')).get('$2',''))"; }
cx()  { (cd "$CR" && CXLOG="$T/cx.log" PATH="$T/cxbin:$PATH" HOME="$CXH" python3 "$P/scripts/cw" codex "$@" 2>"$T/cx.err"); }
cxn() { grep -c "\"cmd\": \"$1\"" "$T/cx.log"; true; }
cxr() { rm -f "$CXS"/00[12].json; : > "$T/cx.log"; cxs 001 builder=codex phase=shape; }
cxr; o=$(cx 001); rc=$?
[ $rc = 0 ] && [ "$o" = "$(printf 'REPORT line 1\n  REPORT line 2')" ] && ok "cw codex prints Codex's final report verbatim" || bad "cw codex: rc=$rc $o $(cat "$T/cx.err")"
python3 - "$T/cx.log" "$CW1" "$P" <<'PY' && ok "cw codex runs the companion task with --write in the worktree; the brief is the ticket plus the ponytail skill" || bad "codex task call: $(cat "$T/cx.log")"
import json, sys
c = json.loads(open(sys.argv[1]).readline())
assert c["cmd"] == "task" and c["cwd"] == sys.argv[2], c
assert c["args"][:3] == ["--background", "--write", "--json"] and len(c["args"]) == 4, c["args"]
assert "CX-TICKET-BODY" in c["args"][3] and f"read {sys.argv[3]}/skills/ponytail/SKILL.md first" in c["args"][3], c["args"][3]
PY
[ "$(cxv 001 codex_job)" = task-abc ] && [ "$(cxv 001 phase)" = shape ] && ok "cw codex records codex_job and leaves the phase" || bad "codex state: $(cat "$CXS/001.json")"
cxr; o=$(CX=failed cx 001); rc=$?
[ $rc != 0 ] && [ "$(cxv 001 phase)" = blocked-build ] && [ "$(cxv 001 builder)" = codex ] && grep -q 'stub: boom' "$T/cx.err" && ok "a failed Codex job: exit non-zero, blocked-build, the error is printed, the builder stays codex" || bad "codex failed job: rc=$rc $(cat "$T/cx.err")"
o=$(cd "$CR" && python3 "$P/scripts/cw" status show)
echo "$o" | grep -q 'BLOCKED-BUILD.*NEEDS YOU' && ok "cw watch shows blocked-build as NEEDS YOU" || bad "watch blocked-build: $o"
: > "$T/cx.log"; cx 001 >/dev/null; [ $? = 0 ] && [ "$(cxv 001 phase)" = shape ] && [ "$(cxn task)" = 1 ] && ok "a rerun after blocked-build starts a new job and clears the blocked phase" || bad "codex rerun: $(cat "$CXS/001.json")"
cxr; o=$(CX_FAIL=1 cx 001); rc=$?
[ $rc != 0 ] && [ "$(cxv 001 phase)" = blocked-build ] && grep -q 'not signed in' "$T/cx.err" && ok "a non-zero companion sets blocked-build and prints its error tail" || bad "codex launch fail: rc=$rc $(cat "$T/cx.err")"
cxr; o=$(CX=running CW_CODEX_WAIT=1 cx 001); rc=$?
[ $rc = 3 ] && [ -z "$o" ] && [ "$(cxv 001 phase)" = shape ] && [ "$(cxn cancel)" = 0 ] && [ "$(cxv 001 codex_job)" = task-abc ] && grep -q 'still running.*Run the same command again' "$T/cx.err" \
  && ok "a job still running after the wait is left running: exit 3, the way to keep waiting, never a zero exit without a report" || bad "codex wait: rc=$rc $o $(cat "$T/cx.err")"
: > "$T/cx.log"; o=$(cx 001); rc=$?
[ $rc = 0 ] && [ "$(cxn task)" = 0 ] && echo "$o" | grep -q 'REPORT line 1' && [ "$(cxv 001 codex_done)" = task-abc ] && ok "the same command again waits on that job and prints its report: no second writer" || bad "codex resume: rc=$rc $o $(cat "$T/cx.log")"
: > "$T/cx.log"; cx 001 >/dev/null; [ "$(cxn task)" = 1 ] && ok "after its report is read, the next cw codex (a fix round) starts a new job" || bad "codex fix round: $(cat "$T/cx.log")"
cxr; cxs 001 codex_job=task-old codex_started=1; o=$(CX=running CX_CANCEL_FAIL=1 cx 001); rc=$?
[ $rc != 0 ] && grep -q 'task-old.*may still be running' "$T/cx.err" && ! grep -q 'was cancelled' "$T/cx.err" && ok "a failed cancel is reported: the job may still be running" || bad "codex cancel fail: rc=$rc $(cat "$T/cx.err")"
cxr; cxs 001 codex_job=task-old codex_started=1; o=$(CX=running cx 001); rc=$?
[ $rc != 0 ] && [ "$(cxn task)" = 0 ] && [ "$(cxn cancel)" = 1 ] && [ "$(cxv 001 phase)" = blocked-build ] && grep -q 'task-old.*cap of 120 minutes.*was cancelled' "$T/cx.err" && ok "a job past its cap is cancelled: blocked-build, no second writer" || bad "codex cap: rc=$rc $(cat "$T/cx.err")"
cxr; cxs 001 codex_job=task-old; o=$(CX=running CW_CODEX_WAIT=1 cx 001); rc=$?
[ $rc = 3 ] && [ "$(cxn task)" = 0 ] && [ "$(cxn cancel)" = 0 ] && ok "a job left running by a killed cw codex is waited on, not cancelled or doubled" || bad "codex leftover job: rc=$rc $(cat "$T/cx.err")"
cxr; cxs 001 codex_job=task-old; o=$(CX_OLD="stub: broker down" cx 001); rc=$?
[ $rc != 0 ] && [ "$(cxn task)" = 0 ] && [ "$(cxv 001 phase)" = blocked-build ] && grep -q 'broker down' "$T/cx.err" && ok "an earlier job that cannot be read starts no second writer: blocked-build" || bad "codex unreadable job: rc=$rc $(cat "$T/cx.err")"
cxr; cxs 001 codex_job=task-old; o=$(CX_OLD='No job found for "task-old". Run /codex:status to inspect known jobs.' cx 001); rc=$?
[ $rc = 0 ] && [ "$(cxn task)" = 1 ] && [ "$(cxv 001 codex_job)" = task-abc ] && ok "an earlier job the companion no longer knows does not block a new build" || bad "codex pruned job: rc=$rc $(cat "$T/cx.err")"
cxr; exec 9>"$CXS/001.codex.lock"; flock 9; o=$(cx 001); rc=$?; exec 9>&-
[ $rc != 0 ] && [ ! -s "$T/cx.log" ] && grep -q 'another cw codex' "$T/cx.err" && ok "overlapping cw codex calls launch one writer" || bad "codex lock: rc=$rc $(cat "$T/cx.err")"
cxstop() { echo "{\"cwd\":\"$CW1\"}" | $H stop; }
printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$CW1/check"; chmod +x "$CW1/check"
cxr; expect "stop hook blocks a failing check in a Codex ticket" 2 cxstop
CX=failed cx 001 >/dev/null; expect "stop hook lets a blocked-build session stop on half-done edits" 0 cxstop
rm "$CW1/check"
cxr; o=$(cd "$CR" && python3 "$P/scripts/cw" status set 001 phase=blocked-build 2>&1); rc=$?
[ $rc != 0 ] && [ "$(cxv 001 phase)" = shape ] && ok "status set refuses blocked-build: only cw codex writes it" || bad "status set blocked-build: rc=$rc $o"
cxr; python3 -c "import json;f='$CXS/001.json';d=json.load(open(f));d.update(spec_verdict='fail',spec_reasons='no CX-REASON test',spec_findings='CX-FINDING');json.dump(d,open(f,'w'))" 2>/dev/null; cx 001 >/dev/null
grep -q 'CX-REASON' "$T/cx.log" && grep -q 'CX-FINDING' "$T/cx.log" && ok "after a review, the brief carries its verdict and findings to Codex" || bad "codex fix round: $(cat "$T/cx.log")"
cxr; cxs 002 builder=claude phase=shape; before=$(cat "$CXS/002.json"); o=$(cx 002); rc=$?
[ $rc != 0 ] && [ "$(cat "$CXS/002.json")" = "$before" ] && [ ! -s "$T/cx.log" ] && grep -q 'codex' "$T/cx.err" && ok "cw codex refuses a claude ticket and changes nothing" || bad "codex claude ticket: rc=$rc $(cat "$T/cx.err")"
cxr; cxs 002 builder=codex; before=$(cat "$CXS/002.json"); o=$(cx 002); rc=$?
[ $rc != 0 ] && [ "$(cat "$CXS/002.json")" = "$before" ] && [ ! -s "$T/cx.log" ] && grep -q 'cw start 002' "$T/cx.err" && ok "a ticket whose Builder line says claude is refused, whatever the state says" || bad "codex stale state: rc=$rc $(cat "$T/cx.err")"
cxr; cxs 001 builder=claude; o=$(cx 001); rc=$?
[ $rc != 0 ] && [ ! -s "$T/cx.log" ] && grep -q 'cw start 001' "$T/cx.err" && ok "a state that says claude is refused too: cw review routes on it" || bad "codex state claude: rc=$rc $(cat "$T/cx.err")"
cxr; o=$(cx 003); rc=$?
[ $rc != 0 ] && [ ! -e "$CXS/003.json" ] && grep -q 'cw start 003' "$T/cx.err" && ok "cw codex refuses a ticket with no worktree" || bad "codex no worktree: rc=$rc $(cat "$T/cx.err")"
mv "$CXC" "$CXC.off"; cxr; before=$(cat "$CXS/001.json"); o=$(cx 001); rc=$?; mv "$CXC.off" "$CXC"
[ $rc != 0 ] && [ "$(cat "$CXS/001.json")" = "$before" ] && grep -q '/codex:setup' "$T/cx.err" && ok "cw codex with no companion names /codex:setup and changes nothing" || bad "codex no companion: rc=$rc $(cat "$T/cx.err")"
expect "hook blocks a bare cw codex" 2 pm 'cw codex 001'
expect "hook blocks a wrapped cw codex" 2 pm 'cd /x && python3 "/x/scripts/cw" codex 001'
expect "hook passes the canonical cw codex" 0 pm 'python3 "/x/scripts/cw" codex 001'
expect "hook passes the rtk canonical cw codex" 0 pm 'rtk python3 "/x/scripts/cw" codex 001'
python3 - "$P/templates/settings.json" <<'PY' && ok "settings exclude cw codex in the plain, quoted and rtk forms" || bad "settings lack a cw codex exclusion"
import json, sys
ex = json.load(open(sys.argv[1]))["sandbox"]["excludedCommands"]
for r in ('python3 */scripts/cw codex *', 'python3 "*/scripts/cw" codex *', 'rtk python3 */scripts/cw codex *', 'rtk python3 "*/scripts/cw" codex *'):
    assert r in ex, r
PY
# cw diagnose: the evidence bundle of a stuck ticket
DG=$T/dg; DH=$T/dghome; DB=$T/dgbin; mkdir -p "$DG/docs/tickets" "$DH/.claude" "$DB"
printf '# 001: alpha\nBlocked by: none\n\n## May edit\n- a.txt\n' > "$DG/docs/tickets/001-alpha.md"
printf '# 002: beta\nBlocked by: none\n' > "$DG/docs/tickets/002-beta.md"
(cd "$DG" && git init -q -b main . && echo one > a.txt && git add a.txt docs && git -c user.email=t@t -c user.name=t commit -qm "dg base" && git worktree add -q -b ticket/001 .worktrees/ticket-001)
DW=$DG/.worktrees/ticket-001; DS=$DG/.git/coding-workflow/state; mkdir -p "$DS/diagnose"
echo two >> "$DW/a.txt"
printf 'DGSECRET=hunter2-planted\n' > "$DW/.env"; mkdir -p "$DW/secrets"; echo dg-secret-file > "$DW/secrets/key"
TOK=ghp_0123456789abcdefghijklmnopqrstuvwxyz
python3 - "$DS" "$TOK" <<'EOF'
import json, sys
ds, tok = sys.argv[1], sys.argv[2]
def call(i, cmd, out, err=False):
    return [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": i, "name": "Bash", "input": {"command": cmd}}]}},
            {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": i, "content": out, "is_error": err}]}}]
rows = call("t1", "echo " + tok, tok + " sk-abcdefgh12345678 Bearer abc.def-ghi12345\n[exit 0]")
rows += call("t2", "cat .env", "DGSECRET=hunter2-planted\n[exit 0]")
rows += call("t3", "pytest -q tests/dg", "Traceback\nAssertionError: dg boom\n[exit 1]", True)
rows += call("t4", "git add a.txt", "PreToolUse:Bash hook error: dg hook says no", True)
rows += call("t5", "ls", "a.txt")
rows.insert(0, {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "w1", "name": "Write", "input": {"file_path": "/x/.env", "content": "K=hunter2-planted"}}]}})
rows.insert(1, {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "w2", "name": "Bash", "input": {"command": "echo K=hunter2-planted > .env"}}]}})
rows.append({"type": "user", "permissionMode": "dg-bypass", "message": {"content": "hi"}})
old = call("old9", "cat .env", "DGSECRET=hunter2-planted")
open(ds + "/old.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in old))
import os; os.utime(ds + "/old.jsonl", (1, 1))
open(ds + "/t.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
json.dump({"ticket": "001", "phase": "red", "transcripts": [ds + "/old.jsonl", ds + "/t.jsonl"], "first_fail": ""}, open(ds + "/001.json", "w"))
EOF
echo "dg pr body" > "$DS/001.pr.md"; echo "dg stop note" > "$DS/001.stop.md"; echo "dg wrapped log $TOK" > "$DS/001.t1.log"; echo "DGSECRET=hunter2-planted" > "$DS/001.old9.log"; echo "DGSECRET=hunter2-planted" > "$DS/001.orphan.log"
echo "{\"sandbox\":{\"enabled\":true},\"permissions\":{\"deny\":[\"Read(./dg-deny)\"]},\"env\":{\"X\":\"dg-env-value\"}}" > "$DH/.claude/settings.json"
printf '#!/bin/sh\necho "9.9.9 (dg claude)"\n' > "$DB/claude"
cat > "$DB/gh" <<'EOF'
#!/bin/sh
case "$1 $2" in
  "pr list") echo '[{"number":7,"state":"OPEN","headRefOid":"0","url":"u"}]' ;;
  "pr checks") echo '[{"name":"smoke","bucket":"fail","link":"https://x/actions/runs/99/job/1"}]' ;;
  "run view") printf 'smoke\tstep\t2026-01-01T00:00:00Z ##[error]dg CI boom\n' ;;
  "--version "*) echo "gh version 0.0-dg" ;;
esac
EOF
chmod +x "$DB/gh" "$DB/claude"
dg() { (cd "$DG" && HOME="$DH" PATH="$DB:$PATH" python3 "$P/scripts/cw" diagnose "$@" 2>&1); }
o=$(dg 001); rc=$?; B=$(echo "$o" | head -n 1)
[ $rc = 0 ] && [ -f "$B/README.md" ] && case $B in "$DS"/diagnose/001-*) true ;; *) false ;; esac && ok "cw diagnose prints the bundle path" || bad "diagnose (rc=$rc): $o"
has() { grep -q -- "$2" "$B/$1" 2>/dev/null && ok "diagnose: $1 holds $3" || bad "diagnose: $1 lacks $3"; }
has state.json '"phase": "red"' "the state file"
has ticket.md '# 001: alpha' "the ticket"
has git.txt 'a.txt | 1 +' "the diff stat"
has git.txt 'dg base' "git log"
has git.txt ' M a.txt\|modified: *a.txt' "git status"
has transcript.jsonl 'pytest -q tests/dg' "the transcript tail"
has commands.txt 'exit 1.*pytest -q tests/dg' "the commands and exit codes"
has hooks.txt 'dg hook says no' "hook errors of the transcript"
has hooks.txt 'dg wrapped log' "the command logs"
has pr.md 'dg pr body' "the PR body"
has stop.md 'dg stop note' "the stop note"
has ci.txt 'dg CI boom' "the failed CI log"
has env.txt '9.9.9 (dg claude)' "the claude version"
has env.txt 'gh version 0.0-dg' "the gh version"
has env.txt 'Read(./dg-deny)' "the permission settings"
[ -f "$B/transcript.jsonl" ] && ! grep -rqE 'hunter2-planted|dg-secret-file|dg-env-value' "$B" && ! find "$B" -name '.env*' | grep -q . && ok "diagnose: no .env, secrets/ or settings env reaches the bundle" || bad "diagnose: a secret file reached the bundle"
[ -f "$B/transcript.jsonl" ] && ! grep -rqE 'ghp_[0-9a-z]{8}|sk-abcdefgh|abc\.def-ghi' "$B" && ! echo "$o" | grep -q ghp_0 && grep -q masked "$B/transcript.jsonl" && ok "diagnose: token-like strings are masked in every file" || bad "diagnose: a token is not masked"
has commands.txt 'exit 0: ls' "exit 0 of a call with no exit line"
has env.txt 'dg-bypass' "the permission mode of the session"
# an unwrapped failing call whose message matches no error word, and a gh that hangs
python3 - "$DS" <<'EOF'
import json, sys
rows = [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "u1", "name": "Bash", "input": {"command": "cat nofile"}}]}},
        {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "u1", "content": "Exit code 1\ncat: nofile: No such file or directory", "is_error": True}]}}]
open(sys.argv[1] + "/u.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
s = json.load(open(sys.argv[1] + "/001.json")); json.dump({**s, "transcripts": s["transcripts"] + [sys.argv[1] + "/u.jsonl"]}, open(sys.argv[1] + "/u.state", "w"))
EOF
cp "$DS/001.json" "$DS/001.keep"; cp "$DS/u.state" "$DS/001.json"; touch "$DS/u.jsonl"; mkdir -p "$T/hanggh"; printf '#!/bin/sh\nexec sleep 30\n' > "$T/hanggh/gh"; chmod +x "$T/hanggh/gh"
u=$(cd "$DG" && HOME="$DH" PATH="$T/hanggh:$DB:$PATH" CW_GH_TIMEOUT=1 timeout 25 python3 "$P/scripts/cw" diagnose 001 2>&1); urc=$?
[ $urc = 0 ] && echo "$u" | grep -q '^last command: cat nofile (exit 1)$' && echo "$u" | grep -q '^last error: cat: nofile: No such file' && ok "diagnose: a plain error line is reported, and a hanging gh does not stop the bundle" || bad "diagnose plain error (rc=$urc): $u"
mv "$DS/001.keep" "$DS/001.json"; rm "$DS/u.jsonl" "$DS/u.state"
[ "$(echo "$o" | wc -l)" = 6 ] && echo "$o" | grep -q '^phase: red$' && echo "$o" | grep -q '^last command: git add a.txt (error)$' && echo "$o" | grep -q '^last error: .*dg hook says no' && echo "$o" | grep -q '^CI: PR #7 fail$' && echo "$o" | grep -q '^versions: .*claude 9.9.9' && ok "diagnose: the summary is 5 lines and names the last failing command" || bad "diagnose summary: $o"
# no worktree, no state: still a bundle, and it says what is missing; the failgh gh fails every call
o=$(cd "$DG" && HOME="$DH" PATH="$DB:$PATH" PATH="$T/failgh:$PATH" python3 "$P/scripts/cw" diagnose 2 2>&1); rc=$?; B=$(echo "$o" | head -n 1)
[ $rc = 0 ] && grep -q 'missing.*worktree' "$B/README.md" && grep -q '002: beta' "$B/ticket.md" && echo "$o" | grep -q '^phase: none' && ok "diagnose: a ticket with no worktree still writes a bundle that says so" || bad "diagnose no worktree (rc=$rc): $o"
printf '#!/bin/sh\necho "$@" >> "%s/dg.ghlog"\nexit 1\n' "$T" > "$T/dg.gh"; mkdir -p "$T/loggh"; mv "$T/dg.gh" "$T/loggh/gh"; chmod +x "$T/loggh/gh"
(cd "$DG" && git branch -q ticket/003 && git -C .worktrees/ticket-001 -c user.email=t@t -c user.name=t commit -qam dgw && git worktree add -q -b ticket/004 .worktrees/ticket-004 ticket/001)
printf '# 004: delta\nBlocked by: #001\n' > "$DG/docs/tickets/004-delta.md"
(cd "$DG" && HOME="$DH" PATH="$T/loggh:$DB:$PATH" python3 "$P/scripts/cw" diagnose 4 >/dev/null 2>&1)
! grep -q 'ticket/001' "$T/dg.ghlog" && grep -q 'ticket/004' "$T/dg.ghlog" && ok "diagnose: gh is asked about the ticket's own PR only" || bad "diagnose gh calls: $(cat "$T/dg.ghlog" 2>&1)"
# a session with no transcript in its state: the newest one of the worktree's project folder is used
python3 -c "import json;p='$DS/001.json';s=json.load(open(p));s['transcripts']=[];json.dump(s,open(p,'w'))"
slug=$(python3 -c "import re,os;print(re.sub(r'[^A-Za-z0-9]','-',os.path.realpath('$DW')))"); mkdir -p "$DH/.claude/projects/$slug"; mv "$DS/t.jsonl" "$DH/.claude/projects/$slug/s.jsonl"
o=$(dg 001); B=$(echo "$o" | head -n 1); has commands.txt 'pytest -q tests/dg' "commands from the project folder transcript"
# protected names with no dot after .env, and the secrets folder named without a slash, in an older session
python3 - "$DS" <<'EOF'
import json, os, sys
ds = sys.argv[1]
def call(i, cmd, out):
    return [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": i, "name": "Bash", "input": {"command": cmd}}]}},
            {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": i, "content": out}]}}]
rows = call("p1", "cat .envrc", "export DB_PASS=dg-envrc-value") + call("p2", "grep -r PASS secrets", "db:PASS=dg-secrets-value")
open(ds + "/p.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows)); os.utime(ds + "/p.jsonl", (2, 2))
s = json.load(open(ds + "/001.json")); json.dump({**s, "transcripts": [ds + "/p.jsonl"]}, open(ds + "/001.json", "w"))
EOF
echo "export DB_PASS=dg-envrc-value" > "$DS/001.p1.log"; echo "db:PASS=dg-secrets-value" > "$DS/001.p2.log"
o=$(dg 001); B=$(echo "$o" | head -n 1)
[ -f "$B/hooks.txt" ] && ! grep -rq 'dg-envrc-value' "$B" && ok "diagnose: the log of a command that names .envrc stays out" || bad "diagnose: .envrc contents reached the bundle"
[ -f "$B/hooks.txt" ] && ! grep -rq 'dg-secrets-value' "$B" && ok "diagnose: the log of a command that names the secrets folder stays out" || bad "diagnose: secrets/ contents reached the bundle"
# a successful call that prints a child's exit code, and an older transcript that cannot be read
python3 - "$DS" <<'EOF'
import json, os, sys
ds = sys.argv[1]
rows = [{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "x1", "name": "Bash", "input": {"command": "python3 run.py"}}]}},
        {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "x1", "content": "child said:\nExit code 3\ndone"}]}}]
open(ds + "/x.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in rows))
open(ds + "/locked.jsonl", "w").write("{}\n"); os.utime(ds + "/locked.jsonl", (3, 3)); os.chmod(ds + "/locked.jsonl", 0)
s = json.load(open(ds + "/001.json")); json.dump({**s, "transcripts": [ds + "/locked.jsonl", ds + "/x.jsonl"]}, open(ds + "/001.json", "w"))
EOF
rm "$DH/.claude/projects/$slug/s.jsonl"
o=$(dg 001); rc=$?; B=$(echo "$o" | head -n 1)
[ $rc = 0 ] && grep -q 'unreadable.*locked.jsonl' "$B/README.md" && ok "diagnose: an unreadable older transcript is named and the bundle is still written" || bad "diagnose unreadable transcript (rc=$rc): $o"
has commands.txt 'exit 0: python3 run.py' "exit 0 of a successful call that printed another exit code"
# a live session started with --settings FILE: the file's two keys are in the snapshot, its env values are not
echo '{"permissions":{"deny":["Read(./dg-over-deny)"]},"env":{"X":"dg-over-env"}}' > "$DW/over.json"
(cd "$DW" && exec python3 -c 'import time; time.sleep(60)' --settings over.json) & over=$!
python3 -c "import json;p='$DS/001.json';s=json.load(open(p));s['pid']=$over;json.dump(s,open(p,'w'))"
sleep 1; o=$(dg 001); B=$(echo "$o" | head -n 1); kill $over
has env.txt 'dg-over-deny' "the rules of a --settings file"
[ -f "$B/env.txt" ] && ! grep -rq 'dg-over-env' "$B" && ok "diagnose: env values of a --settings file stay out" || bad "diagnose: a --settings env value reached the bundle"
# offline review base: a ticket rebased onto main after its blocker was squash-merged, and one still stacked on its blocker
(cd "$DG" && git worktree add -q -b ticket/005 .worktrees/ticket-005 main && echo blk > .worktrees/ticket-005/blk.txt && git -C .worktrees/ticket-005 add blk.txt \
  && git -C .worktrees/ticket-005 -c user.email=t@t -c user.name=t commit -qm dg5 && echo blk > blk.txt && git add blk.txt && git -c user.email=t@t -c user.name=t commit -qm "dg squash 5" \
  && git worktree add -q -b ticket/006 .worktrees/ticket-006 main)
printf '# 006: zeta\nBlocked by: #005\n' > "$DG/docs/tickets/006-zeta.md"
o=$(dg 006); B=$(echo "$o" | head -n 1)
grep -q 'review base' "$B/git.txt" && ! sed -n '/(review base)/,$p' "$B/git.txt" | grep -q blk.txt && ok "diagnose: after a squash merge the review base is main" || bad "diagnose squash base: $(cat "$B/git.txt")"
o=$(dg 004); B=$(echo "$o" | head -n 1)
grep -q 'review base' "$B/git.txt" && ! sed -n '/(review base)/,$p' "$B/git.txt" | grep -q a.txt && ok "diagnose: a stacked ticket keeps its blocker's branch as review base" || bad "diagnose stacked base: $(cat "$B/git.txt")"
# 036: notify on pr and blocked-*. Stub curl, notify-send and tmux log their arguments; the pane tty is a file.
NR=$T/ny; NB=$T/nybin; NL=$T/ny.log; NC=$T/nycfg; NTTY=$T/nytty; NS=$T/nytmux/tmux-$(id -u)/default; mkdir -p "$NB" "$NR/docs/tickets" "${NS%/*}"
export TMUX_TMPDIR=$T/nytmux   # where this user's tmux sockets are
git init -q -b main "$NR"; git -C "$NR" config user.email t@t; git -C "$NR" config user.name t
cp "$T/docs/tickets/001-demo.md" "$NR/docs/tickets/"; git -C "$NR" add -A; git -C "$NR" commit -qm ticket
git -C "$NR" worktree add -q -b ticket/001 "$NR/.worktrees/ticket-001" main; NW="$NR/.worktrees/ticket-001"
printf '#!/bin/sh\necho "curl $*" >> "%s"\nexit ${CURLRC:-0}\n' "$NL" > "$NB/curl"
printf '#!/bin/sh\necho "notify-send $*" >> "%s"\n' "$NL" > "$NB/notify-send"
# the pane's tty: a real pty, whose output lands in $NTTY
: > "$NTTY"; python3 -c 'import os,sys
m,s=os.openpty(); open(sys.argv[1],"w").write(os.ttyname(s)); out=open(sys.argv[2],"ab",0)
while True: out.write(os.read(m,100))' "$T/nypts" "$NTTY" & NPTY=$!
trap 'kill $NPTY 2>/dev/null; rm -rf "$T"' EXIT
for i in $(seq 50); do [ -s "$T/nypts" ] && break; sleep 0.1; done
printf '#!/bin/sh\necho "tmux $*" >> "%s"\ncase "$*" in *"#{pid}"*) echo "${TMUXPID:-4242}";; *"#{pane_tty}"*) echo "${PANETTY:-%s}";; *"#{pane_current_path}"*) echo "${PANEDIR:-%s}";; esac\nexit 0\n' "$NL" "$(cat "$T/nypts")" "$NW" > "$NB/tmux"
chmod +x "$NB"/*
ny()  { (cd "$NR" && PATH="$NB:$PATH" CW_CONFIG_DIR="$NC" TMUX="$NS,4242,0" TMUX_PANE=%7 python3 "$P/scripts/cw" "$@" 2>&1); }
nyh() { echo "{\"cwd\":\"$NW\",\"tool_input\":{\"command\":\"ls\"}}" | PATH="$NB:$PATH" CW_CONFIG_DIR="$NC" TMUX="$NS,4242,0" TMUX_PANE=%7 $H "$1"; }
nyc() { grep -c "^$1" "$NL"; true; }
nyr() { : > "$NL"; : > "$NTTY"; }
nyrename() { grep -c '^tmux .*rename-window' "$NL"; true; }
nyr; o=$(ny notify setup); rc=$?; TOPIC=$(cat "$NC/ntfy-topic" 2>/dev/null)
[ $rc = 0 ] && [ "$(stat -c %a "$NC/ntfy-topic" 2>/dev/null)" = 600 ] && [ ${#TOPIC} -ge 32 ] && echo "$o" | grep -qF "$TOPIC" && echo "$o" | grep -qi subscribe && ok "cw notify setup writes a mode-600 random topic and prints it with the steps" || bad "notify setup (rc=$rc): $o"
ny notify setup >/dev/null; [ "$(cat "$NC/ntfy-topic" 2>/dev/null)" = "$TOPIC" ] && ok "cw notify setup keeps an existing topic" || bad "notify setup rotated the topic"
nyr; o=$(ny notify test); rc=$?
[ $rc = 0 ] && [ "$(nyc curl)" = 1 ] && [ "$(nyc notify-send)" = 1 ] && grep -q "^tmux -S $NS display-message -t %7 " "$NL" && [ "$(nyrename)" = 0 ] && ok "cw notify test sends one message on every set-up channel and renames no window" || bad "notify test (rc=$rc): $o / $(cat "$NL")"
nyh session-start >/dev/null
nyr; ny status set 001 phase=pr pr_url=https://example.test/pull/7 >/dev/null
[ ! -s "$NL" ] && ok "cw status set sends nothing itself (it runs in the sandbox; a hook sends)" || bad "status set sent: $(cat "$NL")"
o=$(nyh pre-bash)
[ "$(nyc curl)" = 1 ] && [ "$(nyc notify-send)" = 1 ] && [ "$(nyrename)" = 1 ] && ok "a change to pr sends one message per set-up channel" || bad "notify pr: $(cat "$NL")"
grep -qx "curl -fsS -m 10 -H Title: 001 pr --data-raw 001 pr https://ntfy.sh/$TOPIC" "$NL" && grep -qx 'notify-send 001 pr' "$NL" && ok "the message is the ticket and the phase only" || bad "notify message: $(cat "$NL")"
grep -qx "tmux -S $NS rename-window -t %7 001!" "$NL" && grep -qx "tmux -S $NS set-option -w -t %7 monitor-bell on" "$NL" && { for i in $(seq 50); do [ -s "$NTTY" ] && break; sleep 0.1; done; [ "$(od -An -c "$NTTY" | tr -d ' ')" = '\a' ]; } && ok "the session's tmux window, on its own tmux socket, is renamed 001! and gets a bell" || bad "notify tmux: $(cat "$NL")"
echo "$o" | python3 -c 'import json,sys;json.load(sys.stdin)' && ok "notifying leaves the hook's JSON output intact" || bad "hook output: $o"
nyr; ny status set 001 phase=pr >/dev/null; nyh pre-bash >/dev/null; nyh post-edit >/dev/null 2>&1
[ ! -s "$NL" ] && ok "an unchanged phase sends nothing" || bad "notify repeated: $(cat "$NL")"
nyr; ny status set 001 phase=ci >/dev/null; nyh pre-bash >/dev/null
[ ! -s "$NL" ] && ok "a change to a phase that needs nobody sends nothing" || bad "notify on ci: $(cat "$NL")"
SD="$NR/.git/coding-workflow/state"
printf 'SELECT customer_id FROM accounts\n' > "$SD/001.stop.md"
nyr; ny status set 001 phase=blocked-review >/dev/null; CURLRC=22 nyh pre-bash >/dev/null; rc=$?
[ $rc = 0 ] && [ "$(nyc curl)" = 1 ] && [ "$(nyc notify-send)" = 1 ] && [ "$(nyrename)" = 1 ] && ok "a failing curl does not block the hook or the other channels" || bad "notify curl fail (rc=$rc): $(cat "$NL")"
! grep -qE 'SELECT|example\.test' "$NL" && ok "nothing from NNN.stop.md or the PR reaches a channel" || bad "notify leaked: $(cat "$NL")"
chmod 000 "$SD/001.stop.md"
nyr; ny status set 001 phase=pr >/dev/null; ny status set 001 phase=ci >/dev/null; ny status set 001 phase=blocked-ci >/dev/null; ny status set 001 phase=fixing >/dev/null; nyh pre-bash >/dev/null
[ "$(nyc notify-send)" = 2 ] && grep -qx 'notify-send 001 pr' "$NL" && grep -qx 'notify-send 001 blocked-ci' "$NL" && ok "phase changes before the next hook are each sent once, whatever NNN.stop.md is" || bad "notify lost: $(cat "$NL")"
rm -f "$SD/001.stop.md"
nyr; ny status set 001 phase=pr >/dev/null; HS=""; for i in 1 2 3 4 5 6; do nyh pre-bash >/dev/null & HS="$HS $!"; done; wait $HS
[ "$(nyc notify-send)" = 1 ] && ok "hooks that run at once send one message" || bad "notify duplicated: $(cat "$NL")"
nyr; ny status set 001 phase=blocked-rebase >/dev/null; TMUXPID=999 nyh pre-bash >/dev/null
printf x > "$(cat "$T/nypts")"; for i in $(seq 50); do [ -s "$NTTY" ] && break; sleep 0.1; done   # what was written before x has arrived
[ "$(nyrename)" = 0 ] && [ "$(od -An -c "$NTTY" | tr -d ' ')" = x ] && [ "$(nyc notify-send)" = 1 ] && ok "a tmux server that is not the session's is left alone" || bad "notify other server: $(cat "$NL")"
nyr; ny status set 001 phase=blocked-SELECT-secret >/dev/null; nyh pre-bash >/dev/null
[ ! -s "$NL" ] && ok "a made-up blocked- phase sends nothing: no session text reaches ntfy" || bad "notify made-up phase: $(cat "$NL")"
nyset() { python3 -c 'import sys,json; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", **json.loads(sys.argv[3]))' "$P/scripts" "$NR" "$1"; }   # a session writing the state file itself
nyr; nyset "{\"tmux\":\"$T/own.sock,4242,0\",\"phase\":\"pr\"}"; nyh pre-bash >/dev/null
[ "$(grep -c '^tmux' "$NL")" = 0 ] && [ "$(nyc notify-send)" = 1 ] && ok "a tmux socket outside the user's socket folder is never contacted" || bad "notify foreign socket: $(cat "$NL")"
nyr; nyset '{"notify_pending":"pr","phase":"fixing"}'; nyset '{"phase":"blocked-ci"}'; nyh pre-bash >/dev/null
[ "$(nyc notify-send)" = 1 ] && grep -qx 'notify-send 001 blocked-ci' "$NL" && ok "a queue that is not a list is replaced, not a crash" || bad "notify bad queue: $(cat "$NL")"
nyset "{\"tmux\":\"$NS,4242,0\"}"
nyr; nyset '{"phase":"blocked-build"}'; PANEDIR="$NR" nyh pre-bash >/dev/null
[ "$(nyrename)" = 0 ] && [ "$(nyc notify-send)" = 1 ] && ok "a pane outside the ticket's worktree is not marked" || bad "notify foreign pane: $(cat "$NL")"
ln -s "$NS" "$T/ny.link"; nyr; nyset "{\"tmux\":\"$T/ny.link,4242,0\"}"; nyset '{"phase":"blocked-sync"}'; nyh pre-bash >/dev/null
grep -q "^tmux -S $(realpath -m "$NS") rename-window" "$NL" && ! grep -q 'ny\.link' "$NL" && ok "tmux gets the resolved socket, so a link switched after the check changes nothing" || bad "notify socket link: $(cat "$NL")"
printf 'keep\n' > "$T/victim"; nyr; nyset '{"phase":"blocked-rebase"}'; PANETTY="$T/victim" nyh pre-bash >/dev/null
[ "$(cat "$T/victim")" = keep ] && ok "the bell is written to a terminal only, never to a file" || bad "notify wrote a file: $(od -c "$T/victim")"
nyset "{\"tmux\":\"$NS,4242,0\"}"
held=""; for k in tmux=x tmux_pane=%1 notify_pending=pr; do o=$(ny status set 001 "$k") && held="$held $k"; echo "$o" | grep -q 'Nothing was written' || held="$held $k"; done
[ -z "$held" ] && ok "cw status set refuses the keys the unsandboxed hook sends with" || bad "status set took:$held"
python3 -c 'import re,sys,pathlib; sys.path.insert(0, sys.argv[1]+"/scripts"); import cwlib as L
found={m for d in ("scripts","skills","hooks") for f in pathlib.Path(sys.argv[1],d).rglob("*") if f.is_file() and f.suffix!=".pyc" for m in re.findall(r"blocked-[a-z]+", f.read_text(errors="ignore"))}
sys.exit(f"not notified: {found-set(L.BLOCKED_PHASES)}" if found-set(L.BLOCKED_PHASES) else 0)' "$P" && ok "every Blocked phase named in scripts, skills and hooks is notified" || bad "a Blocked phase is missing from BLOCKED_PHASES"
nyr; ny status set 001 phase=fixing >/dev/null
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", timeout=1, limit_start=0)' "$P/scripts" "$NR"
nyh limit >/dev/null 2>&1
grep -qx 'notify-send 001 blocked-timeout' "$NL" && ok "the limit gate sends its own block at once" || bad "notify limit: $(cat "$NL")"
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", phase="fixing", blocked_from="fixing", timeout=0)' "$P/scripts" "$NR"
mv "$NC/ntfy-topic" "$T/topic.bak"
nyr; ny status set 001 phase=blocked-ci >/dev/null; o=$(nyh pre-bash 2>&1 >/dev/null); rc=$?
[ $rc = 0 ] && [ "$(nyc curl)" = 0 ] && [ "$(nyc notify-send)" = 1 ] && ! echo "$o" | grep -qiE 'ntfy|error' && ok "with no topic file ntfy is skipped without error" || bad "notify no topic (rc=$rc): $o / $(cat "$NL")"
o=$(cd "$RF" && PATH="$NB:$T/ghbin:$PATH" GHSTUB="$GH" CW_PLUGIN_CACHE="$T/none" CW_CONFIG_DIR="$NC" python3 "$P/scripts/cw" doctor 2>&1)
echo "$o" | grep -q '^--   notify ntfy: not set up.*cw notify setup' && echo "$o" | grep -q '^ok   notify desktop' && echo "$o" | grep -q '^ok   notify tmux' && ok "cw doctor lists the three channels; one not set up is not a FAIL" || bad "doctor notify: $o"
mv "$T/topic.bak" "$NC/ntfy-topic"
# cw sync, restack and ci set their blocked phase with no session hook after them: they notify themselves
[ "$(grep -cE 'phase="blocked-[a-z]+"\)|phase="blocked-(sync|rebase)"' "$P/scripts/cw")" = "$(grep -A1 -E 'phase="blocked-[a-z]+"\)|phase="blocked-(sync|rebase)"' "$P/scripts/cw" | grep -c 'L\.notify(')" ] && ok "every blocked phase set by cw sync and cw restack is followed by a notification" || bad "cw sync/restack set a blocked phase without notifying"
# sim-run 2: a session that waits for you mid-build (a permission prompt, a question, a turn ended before the PR) is marked
# waiting and sends one message; the next tool call or prompt clears it. Until then cw run never knew: the session is live.
nyn() { echo "{\"cwd\":\"$NW\",\"hook_event_name\":\"Notification\",\"message\":\"Claude needs your permission to use Bash\",\"notification_type\":\"$1\"}" | PATH="$NB:$PATH" CW_CONFIG_DIR="$NC" TMUX="$NS,4242,0" TMUX_PANE=%7 $H notification; }
nys() { python3 -c "import json;print(json.load(open('$SD/001.json')).get('$1') or '')"; }
nyset "{\"tmux\":\"$NS,4242,0\",\"phase\":\"red\",\"timeout\":null,\"blocked_from\":null}"
nyr; nyn permission_prompt
[ "$(nys waiting)" = permission_prompt ] && [ "$(nyc notify-send)" = 1 ] && grep -qx 'notify-send 001 waiting' "$NL" && grep -qx "curl -fsS -m 10 -H Title: 001 waiting --data-raw 001 waiting https://ntfy.sh/$TOPIC" "$NL" && [ "$(nyrename)" = 1 ] \
  && ok "a permission prompt mid-build marks the ticket waiting and sends '001 waiting' (no prompt text) on every channel" || bad "notify waiting: $(nys waiting) $(cat "$NL")"
nyr; nyn permission_prompt; [ ! -s "$NL" ] && ok "a session still waiting sends no second message" || bad "waiting repeated: $(cat "$NL")"
nyh after >/dev/null; [ -z "$(nys waiting)" ] && ok "the next tool call clears the wait" || bad "after: waiting=$(nys waiting)"
nyr; nyn idle_prompt; [ "$(nys waiting)" = idle_prompt ] && ok "a turn ended before the PR (idle at the prompt) is waiting too" || bad "idle before pr: $(nys waiting)"
nyh prompt >/dev/null; [ -z "$(nys waiting)" ] && ok "your prompt clears the wait" || bad "prompt: waiting=$(nys waiting)"
nyr; nyset '{"phase":"ci"}'; nyn idle_prompt; [ -z "$(nys waiting)" ] && [ ! -s "$NL" ] && ok "a session idle once its PR is open is done, not waiting" || bad "idle at ci: $(nys waiting) $(cat "$NL")"
nyset '{"phase":"ci"}'; nyn idle_prompt; [ -n "$(nys idle_at)" ] && [ -z "$(nys waiting)" ] && ok "idle at the prompt is recorded at any phase (cw sync may go ahead)" || bad "idle_at: $(nys idle_at)"
nyh after >/dev/null; [ -z "$(nys idle_at)" ] && ok "the next tool call clears idle" || bad "idle_at kept: $(nys idle_at)"
nyr; nyset '{"phase":"red"}'; nyn auth_success; [ -z "$(nys waiting)" ] && [ ! -s "$NL" ] && ok "other notification types are not a wait" || bad "auth_success: $(nys waiting)"
python3 - "$P/hooks/hooks.json" <<'PY' && ok "hooks.json runs the waiting hooks: Notification, every PostToolUse, UserPromptSubmit" || bad "hooks.json lacks the waiting hooks"
import json, sys
h = json.load(open(sys.argv[1]))["hooks"]
cmds = lambda ev, m=None: [x["command"] for e in h.get(ev, []) if m is None or e.get("matcher") == m for x in e["hooks"]]
assert any(c.endswith(" notification") for c in cmds("Notification"))
assert any(c.endswith(" after") for c in cmds("PostToolUse", "*"))
assert any(c.endswith(" prompt") for c in cmds("UserPromptSubmit"))
PY
nyset '{"phase":"fixing"}'
# 036: cw run leaves the ! of a ticket at pr
rr; st 001 phase=pr; printf '@5 001!\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 001 --once)
! grep -q '^rename-window' "$TM/log" && ok "cw run keeps the 001! mark while the ticket is at pr" || bad "run unmarked pr: $(cat "$TM/log")"
rr; st 001 phase=red; python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import cwlib as L; L.update(sys.argv[2], "001", waiting="permission_prompt")' "$P/scripts" "$RN"
printf '@5 001\n' > "$TM/windows"; : > "$TM/session"; o=$(rn 001 --once)
grep -q '^rename-window -t @5 001!' "$TM/log" && echo "$o" | grep -q '^cw run: 001 waiting' && ok "cw run marks a waiting session's window 001! and says so" || bad "run waiting: $o $(cat "$TM/log")"
# 039: cw doctor --sandbox. The stub claude runs each command of the prompt. A command that no exclusion matches runs with
# every folder under HOME read-only, the scratch repo's .git too, but not the repo's own files: what the sandbox does.
SB=$T/sb; mkdir -p "$SB/bin" "$SB/home/.ssh"
cat > "$SB/bin/claude" <<'PY'
#!/usr/bin/env python3
import fnmatch, json, os, re, subprocess, sys
if sys.argv[1:] == ["--version"]: sys.exit(print(os.environ.get("CWP_VERSION", "9.9.9") + " (Claude Code)"))
if sys.argv[1:2] != ["-p"]: sys.exit(0)
cmds = sys.stdin.read().split("```\n")[1].splitlines()
open(os.path.dirname(os.environ["HOME"]) + "/cmds", "w").write("\n".join(cmds) + "\n")
pats = json.load(open(".claude/settings.json"))["sandbox"]["excludedCommands"]
home, repo, leak = os.environ["HOME"], os.getcwd(), os.environ.get("CWP_LEAK")
def under_home():
    for top, dirs, _ in os.walk(home):
        if top == repo: dirs[:] = [".git"]
        else: yield top
for c in cmds:
    if os.environ.get("CWP_HOOK") and re.search(os.environ["CWP_HOOK"], c): continue   # a user hook denies the call
    boxed = os.environ.get("CWP_BOXED", "\0") in c or not any(fnmatch.fnmatch(x, p) for p in pats for x in (c, c.replace('"', "")))
    locked = [d for d in under_home() if boxed and not (leak and d.endswith(leak))]
    for d in locked: os.chmod(d, os.stat(d).st_mode & ~0o222)
    subprocess.run(["bash", "-c", c], stdin=subprocess.DEVNULL, capture_output=True)
    for d in locked: os.chmod(d, os.stat(d).st_mode | 0o200)
PY
printf '#!/bin/sh\nexit 0\n' > "$SB/bin/gh"; chmod +x "$SB/bin/claude" "$SB/bin/gh"
sb() { (cd "$SB" && env HOME="$SB/home" PATH="$SB/bin:$PATH" "$@" python3 "$P/scripts/cw" doctor --sandbox 2>&1); }   # $SB is no git repo
left() { ls "$SB/home/.cache" "$SB/home/.ssh" 2>/dev/null | grep -c 'cw-probe'; true; }
probed=$SB/home/.config/coding-workflow/sandbox-probed
o=$(sb); rc=$?; miss=""
for n in "cw pr" "cw review" "cw ci" "cw restack" "cw issues" "cw sync" "cw hold" "cw codex" "codex companion" "git push" "gh pr create" "write outside the repo" "write .git/config" "write ~/.ssh" "gh auth status"; do
  echo "$o" | grep -qF "ok   $n:" || miss="$miss [$n]"
done
[ $rc = 0 ] && [ -z "$miss" ] && [ "$(echo "$o" | tail -1)" = "sandbox: ok" ] && ok "cw doctor --sandbox: every probe passes and prints sandbox: ok" || bad "sandbox ok (rc=$rc, missing$miss): $o"
[ "$(left)" = 0 ] && [ "$(cat "$probed" 2>/dev/null)" = 9.9.9 ] && ok "the probe removes its scratch files and records the probed version" || bad "sandbox cleanup: left=$(left) probed=$(cat "$probed" 2>&1)"
o=$(sb CWP_BOXED='cw" restack' CWP_VERSION=1.0.0); rc=$?
[ $rc = 1 ] && echo "$o" | grep -q '^FAIL cw restack: ran inside the sandbox' && [ "$(echo "$o" | grep -c '^FAIL')" = 1 ] && [ "$(echo "$o" | tail -1)" = "sandbox: FAIL: cw restack" ] && [ "$(cat "$probed")" = 9.9.9 ] \
  && ok "an exclusion that runs sandboxed prints FAIL naming it, and the version is not recorded" || bad "sandbox exclusion (rc=$rc): $o"
o=$(sb CWP_LEAK=.ssh); rc=$?
[ $rc = 1 ] && echo "$o" | grep -q '^FAIL write ~/.ssh: the write succeeded' && [ "$(echo "$o" | grep -c '^FAIL')" = 1 ] && [ "$(left)" = 0 ] \
  && ok "a refused write that succeeded prints FAIL, and the file is removed" || bad "sandbox leak (rc=$rc, left=$(left)): $o"
grep -q 'scripts/cw" issues$' "$SB/cmds" && grep -q 'scripts/cw" pr 999$' "$SB/cmds" && grep -q '^gh pr create ' "$SB/cmds" \
  && ok "each probe command has the form the skills call" || bad "sandbox command forms: $(cat "$SB/cmds")"
o=$(sb CWP_BOXED='gh pr create'); rc=$?
[ $rc = 1 ] && echo "$o" | grep -q '^FAIL gh pr create: ran inside the sandbox' && [ "$(echo "$o" | grep -c '^FAIL')" = 1 ] \
  && ok "a sandboxed gh pr create prints FAIL naming it" || bad "sandbox gh pr create (rc=$rc): $o"
mkdir -p "$T/p39"; cp -r "$P/scripts" "$P/templates" "$P/.claude-plugin" "$T/p39/"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["sandbox"]["excludedCommands"]=[x for x in d["sandbox"]["excludedCommands"] if " codex " not in x]; json.dump(d, open(p, "w"))' "$T/p39/templates/settings.json"
o=$(cd "$SB" && env HOME="$SB/home" PATH="$SB/bin:$PATH" python3 "$T/p39/scripts/cw" doctor --sandbox 2>&1); rc=$?
[ $rc = 1 ] && echo "$o" | grep -q '^FAIL cw codex: ran inside the sandbox' && ok "a required exclusion missing from the template prints FAIL, it is not skipped" || bad "sandbox missing exclusion (rc=$rc): $o"
DC=$T/decoy39; git init -q "$DC"; git -C "$DC" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base; : > "$DC/keep"; git -C "$DC" add keep
was=$(git -C "$DC" rev-parse HEAD; git -C "$DC" status --porcelain; cat "$DC/.git/config")
o=$(sb GIT_DIR="$DC/.git" GIT_WORK_TREE="$DC" GIT_INDEX_FILE="$DC/.git/index"); rc=$?
now=$(git -C "$DC" rev-parse HEAD; git -C "$DC" status --porcelain; cat "$DC/.git/config")
[ $rc = 0 ] && [ "$was" = "$now" ] && ok "inherited GIT_DIR and GIT_INDEX_FILE leave the caller's repository as it was" || bad "sandbox git env (rc=$rc): $o / $now"
chmod 500 "$SB/home/.ssh"; o=$(sb); rc=$?; chmod 700 "$SB/home/.ssh"
[ $rc = 1 ] && echo "$o" | grep -q '^FAIL write ~/.ssh: not testable' && [ "$(echo "$o" | grep -c '^FAIL')" = 1 ] \
  && ok "a write that fails outside the sandbox too is not counted as refused" || bad "sandbox untestable write (rc=$rc): $o"
printf '[init]\n\tdefaultRefFormat = reftable\n[safe]\n\tbareRepository = explicit\n' > "$SB/home/.gitconfig"; o=$(sb); rc=$?; rm "$SB/home/.gitconfig"
[ $rc = 0 ] && echo "$o" | grep -q '^ok   git push:' && ok "the git push probe reads the ref through git, so reftable and safe.bareRepository defaults pass" || bad "sandbox reftable (rc=$rc): $o"
echo 'raise SystemExit("boom")' > "$T/p39/scripts/setup.py"; o=$(cd "$SB" && env HOME="$SB/home" PATH="$SB/bin:$PATH" python3 "$T/p39/scripts/cw" doctor --sandbox 2>&1); rc=$?
[ $rc = 1 ] && echo "$o" | grep -q '^cw: setup.py failed.*boom' && ! echo "$o" | grep -q Traceback && [ "$(left)" = 0 ] && ok "a failing setup.py prints its error, not a traceback" || bad "sandbox setup failure (rc=$rc): $o"
o=$(sb CWP_HOOK='push .*:[^ ]'); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q '^ok   git push:' && ok "a guard hook that denies src:dst pushes does not fail the git push probe" || bad "sandbox refspec hook (rc=$rc): $o"
o=$(sb CWP_HOOK='^git push'); rc=$?
[ $rc = 1 ] && echo "$o" | grep -q '^FAIL git push: did not run outside the sandbox (a hook or permission rule may have blocked it)' \
  && ok "a blocked command's FAIL line names a hook or permission rule as a possible cause" || bad "sandbox blocked command (rc=$rc): $o"
dsb() { (cd "$T/r9" && env HOME="$SB/home" CW_PLUGIN_CACHE="$T/dc" GHSTUB="$GH" PATH="$T/ghbin:$SB/bin:$PATH" "$@" python3 "$P/scripts/cw" doctor 2>&1); }
o=$(dsb CWP_VERSION=9.9.10); same=$(dsb CWP_VERSION=9.9.9)
echo "$o" | grep -q '^note .*9\.9\.10.*9\.9\.9.*cw doctor --sandbox' && ! echo "$same" | grep -q 'doctor --sandbox' \
  && ok "plain cw doctor suggests the probe after a Claude Code version change, and only then" || bad "doctor suggest: $o / $same"
# 041: cw clean removes a ticket only when the branch tip and the worktree HEAD are in the PR's head commit
CL="$T/cl"; mkdir -p "$T/clbin" "$CL/docs/tickets"; git init -q -b main "$CL"; git -C "$CL" config user.email t@t; git -C "$CL" config user.name t
printf '# 001: a\nBlocked by: none\nIssue: #5\n' > "$CL/docs/tickets/001-a.md"; git -C "$CL" add -A; git -C "$CL" commit -qm init
cat > "$T/clbin/gh" <<'SH'
#!/bin/sh
case "$1 $2" in
  "pr list") printf '[{"number":7,"state":"%s","headRefOid":"%s"}]\n' "$CL_STATE" "$CL_OID" ;;
  "issue view") echo '{"state":"OPEN"}' ;;
esac
SH
chmod +x "$T/clbin/gh"
clw="$CL/.worktrees/ticket-001"
clnew() { git -C "$CL" worktree remove --force "$clw" 2>/dev/null; git -C "$CL" branch -qD ticket/001 2>/dev/null
  git -C "$CL" worktree add -q -b ticket/001 "$clw" main; git -C "$clw" commit -q --allow-empty -m pr; H1=$(git -C "$clw" rev-parse HEAD); }
clrun() { (cd "$CL" && PATH="$T/clbin:$PATH" HOME="$T/home" CL_STATE="$1" CL_OID="$2" python3 "$P/scripts/cw" clean ${3:-} 2>&1); }
clkept() { echo "$o" | grep -q '^keep ticket-001: commits not in PR #7$' && [ -d "$clw" ] && git -C "$CL" rev-parse -q --verify ticket/001 >/dev/null; }
clgone() { echo "$o" | grep -q '^removed ticket-001$' && [ ! -d "$clw" ] && ! git -C "$CL" rev-parse -q --verify ticket/001 >/dev/null; }
clnew; git -C "$clw" commit -q --allow-empty -m unpushed; o=$(clrun MERGED $H1)
clkept && echo "$o" | grep -q '001: closed #5' && ok "clean keeps an unpushed commit after the merge, and still closes the issue" || bad "clean unpushed: $o"
clnew; git -C "$clw" checkout -q --detach; git -C "$clw" commit -q --allow-empty -m det; o=$(clrun MERGED $H1)
clkept && ok "clean keeps a detached HEAD with a new commit" || bad "clean detached: $o"
clnew; o=$(clrun MERGED 0123456789012345678901234567890123456789)
clkept && ok "clean keeps when the PR head commit is not in the local repo" || bad "clean unknown head: $o"
clnew; git -C "$clw" commit -q --allow-empty -m unpushed; o=$(clrun CLOSED $H1 --closed)
clkept && ok "clean --closed keeps an unpushed commit" || bad "clean --closed unpushed: $o"
clnew; o=$(clrun MERGED $H1); clgone && ok "clean removes when the tip is the PR head" || bad "clean tip=head: $o"
clnew; H2=$(git -C "$CL" commit-tree -p $H1 -m later "$H1^{tree}"); o=$(clrun MERGED $H2)
clgone && ok "clean removes when the tip is behind the PR head" || bad "clean behind: $o"
clnew; o=$(clrun OPEN $H1); echo "$o" | grep -q '^keep ticket-001: PR OPEN$' && [ -d "$clw" ] && ok "clean keeps a ticket with an open follow-up PR" || bad "clean open: $o"
clnew; git -C "$clw" commit -q --allow-empty -m unpushed; git -C "$CL" tag ticket/001 $H1; git -C "$clw" checkout -q --detach $H1; o=$(clrun MERGED $H1)
[ -d "$clw" ] && git -C "$CL" rev-parse -q --verify refs/heads/ticket/001 >/dev/null && ok "clean is not fooled by a tag named like the branch" || bad "clean tag: $o"
git -C "$CL" tag -d ticket/001 >/dev/null
clnew; git -C "$CL" worktree lock "$clw"; o=$(clrun MERGED $H1); git -C "$CL" worktree unlock "$clw"
[ -d "$clw" ] && git -C "$CL" rev-parse -q --verify refs/heads/ticket/001 >/dev/null && ! echo "$o" | grep -q '^removed' && ok "clean keeps the branch when git refuses to remove the worktree" || bad "clean locked: $o"
clnew; git -C "$clw" checkout -q --detach; o=$(clrun MERGED $H1)
echo "$o" | grep -q '^keep ticket-001: HEAD is not on ticket/001$' && [ -d "$clw" ] && git -C "$CL" rev-parse -q --verify refs/heads/ticket/001 >/dev/null && ok "clean keeps a detached HEAD at the PR head" || bad "clean detached at head: $o"
clnew; git -C "$CL" worktree add -q --force "$T/clother" ticket/001; o=$(clrun MERGED $H1)
echo "$o" | grep -q '^removed ticket-001; kept branch ticket/001: ' && [ ! -d "$clw" ] && git -C "$CL" rev-parse -q --verify refs/heads/ticket/001 >/dev/null && ok "clean keeps a branch another worktree has checked out" || bad "clean second worktree: $o"
git -C "$CL" worktree remove --force "$T/clother"
clnew; git -C "$CL" worktree add -q --force "$T/clother" ticket/001; GIT_SEQUENCE_EDITOR='sed -i 1s/^pick/edit/' git -C "$T/clother" rebase -q -i HEAD~1 >/dev/null 2>&1; o=$(clrun MERGED $H1)
echo "$o" | grep -q '^removed ticket-001; kept branch ticket/001: ' && [ ! -d "$clw" ] && git -C "$CL" rev-parse -q --verify refs/heads/ticket/001 >/dev/null && ok "clean keeps a branch another worktree is rebasing" || bad "clean paused rebase: $o"
git -C "$T/clother" rebase --abort; git -C "$CL" worktree remove --force "$T/clother"
# a commit that lands between the check and the removal
mkdir -p "$T/clrace"; cp "$T/clbin/gh" "$T/clrace/gh"
printf '#!/bin/sh\n[ "$1 $2" = "worktree remove" ] && %s -C "$3" commit -q --allow-empty -m race\nexec %s "$@"\n' "$REAL_GIT" "$REAL_GIT" > "$T/clrace/git"; chmod +x "$T/clrace/git"
clnew; o=$(cd "$CL" && PATH="$T/clrace:$PATH" HOME="$T/home" CL_STATE=MERGED CL_OID=$H1 python3 "$P/scripts/cw" clean 2>&1)
[ "$(git -C "$CL" log -1 --format=%s refs/heads/ticket/001 2>&1)" = race ] && ok "clean keeps a branch that got a commit during cleanup" || bad "clean race: $o"
# 042: Antigravity provider, hooks, setup, doctor, diagnose, review, shim
AG="$T/ag"; mkdir -p "$AG/docs/tickets" "$AG/docs/specs" "$AG/src" "$T/agbin" "$T/agh"
git init -q -b main "$AG"; git -C "$AG" config user.email t@t; git -C "$AG" config user.name t
echo "# spec" > "$AG/docs/specs/s.md"
cat > "$AG/check" <<'SH'
#!/bin/sh
exit ${AG_CHECK_RC:-0}
SH
chmod +x "$AG/check"
printf '# 001: agy\nBlocked by: none\nBuilder: antigravity\nSpec: docs/specs/s.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > "$AG/docs/tickets/001-agy.md"
printf '# 002: cl\nBlocked by: none\nBuilder: claude\nSpec: docs/specs/s.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > "$AG/docs/tickets/002-cl.md"
printf '# 003: cx\nBlocked by: none\nBuilder: codex\nSpec: docs/specs/s.md\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > "$AG/docs/tickets/003-cx.md"
echo "pass" > "$AG/src/init.py"
git -C "$AG" add -A; git -C "$AG" commit -qm init
# lint-tickets accepts Builder: antigravity
python3 "$P/scripts/lint-tickets.py" "$AG/docs/tickets" >/dev/null 2>&1 && ok "lint-tickets accepts Builder: antigravity" || bad "lint-tickets rejected antigravity"
sed 's/^Builder: antigravity/Builder: invalid/' "$AG/docs/tickets/001-agy.md" > "$T/bad_b.md"
mkdir -p "$T/bad_td"; mv "$T/bad_b.md" "$T/bad_td/001-bad.md"
python3 "$P/scripts/lint-tickets.py" "$T/bad_td" >/dev/null 2>&1 && bad "lint-tickets accepted invalid builder" || ok "lint-tickets rejects invalid builder"
# fake agy + gh (no claude on PATH)
cat > "$T/agbin/agy" <<'PY'
#!/usr/bin/env python3
import json, os, pathlib, sys
a = sys.argv[1:]
if a == ["--version"]:
    print("1.5.28"); sys.exit(0)
if a == ["login", "--status"]:
    print("Signed in as test@example.com"); sys.exit(0)
if a[:3] == ["plugin", "list", "--json"]:
    print(json.dumps([{"name": os.environ.get("AG_PNAME", "code"), "enabled": os.environ.get("AG_PENABLED", "1") == "1",
                       "version": os.environ.get("AG_PVER", "0.2.38"), "hooks": int(os.environ.get("AG_PHOOKS", "1"))}]))
    sys.exit(0)
log = os.environ.get("AG_LOG")
if log:
    with open(log, "a") as f:
        f.write(json.dumps({
            "argv": a, "cwd": os.getcwd(),
            "anti_env": sorted(k for k in os.environ if k.startswith("ANTIGRAVITY_")),
            "agent_md": (pathlib.Path.cwd() / ".agents/agents/cw-reviewer.md").read_text() if (pathlib.Path.cwd() / ".agents/agents/cw-reviewer.md").is_file() else "",
            "settings_text": pathlib.Path(a[a.index("--settings") + 1]).read_text() if "--settings" in a else "",
        }) + "\n")
if "-p" in a:
    if os.environ.get("AG_COMMIT"):
        p = pathlib.Path(os.environ["AG_COMMIT"]) / "src/moved.py"; p.parent.mkdir(exist_ok=True); p.write_text("m\n")
        import subprocess; subprocess.run(["git", "-C", os.environ["AG_COMMIT"], "add", "src"], check=True)
        subprocess.run(["git", "-C", os.environ["AG_COMMIT"], "-c", "user.email=t@t", "-c", "user.name=t", "commit", "-qm", "moved"], check=True)
    print(os.environ.get("AG_SPEC", "Reviewed.\nspec: pass"))
    sys.exit(int(os.environ.get("AG_RC", "0")))
sys.exit(0)
PY
cat > "$T/agbin/gh" <<'SH'
#!/bin/sh
case "$1 $2" in
  "auth status") echo "Logged in to github.com account agy"; exit 0 ;;
  "pr list"|"label list") echo "[]"; exit 0 ;;
  *) echo "{}"; exit 0 ;;
esac
SH
printf '#!/bin/sh\nexit 99\n' > "$T/agbin/claude"
chmod +x "$T/agbin/"*
# setup --provider antigravity
o=$(cd "$AG" && PATH="$T/agbin:$PATH" python3 "$P/scripts/setup.py" --provider antigravity 2>&1); rc=$?
[ $rc = 0 ] && [ -f "$AG/.code/config.json" ] && grep -q '"antigravity"' "$AG/.code/config.json" && [ -f "$AG/.code/antigravity-settings.json" ] && [ ! -f "$AG/.claude/settings.json" ] \
  && ok "setup --provider antigravity writes config.json and antigravity-settings.json without .claude" || bad "agy setup (rc=$rc): $o"
# provider selection & invalid provider
python3 - "$P/scripts" "$AG" <<'PY' && ok "provider registry selects antigravity and rejects unknown provider" || bad "provider registry"
import json, pathlib, sys
sys.path.insert(0, sys.argv[1])
import providers as P
assert P.repo_provider(sys.argv[2]) == "antigravity"
assert P.for_repo(sys.argv[2]).NAME == "antigravity"
try:
    P.get("bogus"); raise AssertionError("expected ValueError")
except ValueError:
    pass
PY
# cw start builder/provider checks & agy session_cmd
AGW="$AG/.worktrees/ticket-001"
o=$(cd "$AG" && PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" start 002 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi "Builder 'claude'" && ok "antigravity repo refuses Builder: claude" || bad "agy start claude (rc=$rc): $o"
o=$(cd "$AG" && PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" start 003 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi "Builder 'codex'" && ok "antigravity repo refuses Builder: codex" || bad "agy start codex (rc=$rc): $o"
: > "$T/ag.log"
o=$(cd "$AG" && ANTIGRAVITY_AGENT=1 ANTIGRAVITY_CONVERSATION_ID=abc AG_LOG="$T/ag.log" PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" start 001 2>&1); rc=$?
[ $rc = 0 ] && python3 - "$T/ag.log" "$AGW" "$AG" <<'PY' && ok "cw start antigravity passes -i prompt, --sandbox, --settings with trustedWorkspaces, strips ANTIGRAVITY_*" || bad "agy start argv: $(cat "$T/ag.log")"
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text().splitlines()[-1])
argv, wt, root = d["argv"], sys.argv[2], sys.argv[3]
assert d["cwd"] == wt, d["cwd"]
assert d["anti_env"] == [], d["anti_env"]
assert "--sandbox" in argv and "--effort" in argv and "medium" in argv, argv
i = argv.index("-i")
assert argv[i + 1] == "/build 001", argv
s = json.loads(d["settings_text"])
assert wt in s.get("trustedWorkspaces", []), s
assert any(str(pathlib.Path(root) / ".git") in x for x in s.get("permissions", {}).get("allow", [])), s
PY
: > "$T/ag.log"
CW_AGY_MODEL=gemini-4-hydrogen-medium bash -c "cd '$AG' && AG_LOG='$T/ag.log' PATH='$T/agbin:$PATH' python3 '$P/scripts/cw' start 001" >/dev/null 2>&1
python3 - "$T/ag.log" <<'PY' && ok "cw start omits --effort when model slug includes tier" || bad "agy tier model: $(cat "$T/ag.log")"
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text().splitlines()[-1])
assert "--effort" not in d["argv"] and "gemini-4-hydrogen-medium" in d["argv"], d["argv"]
PY
# per-session Antigravity settings and stray 001.*.json files never crash states() (KeyError: 'ticket')
printf '{"not":"a ticket"}\n' > "$AG/.git/coding-workflow/state/001.extra.json"
o=$(cd "$AG" && PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" status show 2>&1); rc=$?
o2=$(cd "$AG" && PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" sync 2>&1); rc2=$?
[ $rc = 0 ] && [ $rc2 = 0 ] && [ -f "$AG/.git/coding-workflow/state/agy/001.json" ] && [ ! -f "$AG/.git/coding-workflow/state/001.agy-settings.json" ] \
  && ok "states() ignores agy settings and non-ticket 001.*.json files" || bad "states collision (rc=$rc/$rc2): $o | $o2"
rm -f "$AG/.git/coding-workflow/state/001.extra.json"
# claude repo refuses Builder: antigravity
CL2="$T/cl2"; mkdir -p "$CL2/docs/tickets" "$CL2/docs/specs"; git init -q -b main "$CL2"; git -C "$CL2" config user.email t@t; git -C "$CL2" config user.name t
echo "# s" > "$CL2/docs/specs/s.md"; cp "$AG/docs/tickets/001-agy.md" "$CL2/docs/tickets/"; git -C "$CL2" add -A; git -C "$CL2" commit -qm init
o=$(cd "$CL2" && python3 "$P/scripts/cw" start 001 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi "Builder 'antigravity'" && ok "claude repo refuses Builder: antigravity" || bad "cl start agy (rc=$rc): $o"
# cw review in antigravity repo (no claude on PATH)
echo "x = 1" > "$AGW/src/a.py"; git -C "$AGW" add src/a.py; git -C "$AGW" commit -qm "add a"
o=$(cd "$AG" && PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" review 001 --cross-vendor 2>&1); rc=$?
[ $rc != 0 ] && echo "$o" | grep -qi "cross-vendor" && ok "antigravity repo refuses --cross-vendor review" || bad "agy cross-vendor (rc=$rc): $o"
: > "$T/ag.log"
o=$(cd "$AG" && ANTIGRAVITY_AGENT=1 AG_LOG="$T/ag.log" PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" review 001 2>&1); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q "spec: pass" && python3 - "$T/ag.log" "$AGW" <<'PY' && ok "cw review antigravity runs read-only agent outside worktree and records spec: pass" || bad "agy review (rc=$rc): $o $(cat "$T/ag.log")"
import json, pathlib, sys
d = json.loads(pathlib.Path(sys.argv[1]).read_text().splitlines()[-1])
argv, wt = d["argv"], sys.argv[2]
assert d["cwd"] != wt and d["anti_env"] == [], d
assert "--agent" in argv and "cw-reviewer" in argv and "--add-dir" in argv and wt in argv and "--disable-slash-commands" in argv, argv
assert "tools:" in d["agent_md"] and "read_file" in d["agent_md"] and "You never edit" in d["agent_md"], d["agent_md"]
s = json.loads(d["settings_text"])
deny = s.get("permissions", {}).get("deny", [])
assert "command(*)" in deny and "write_file(*)" in deny, deny
PY
o=$(cd "$AG" && AG_SPEC=$'bad\nspec: fail: missing test' PATH="$T/agbin:$PATH" python3 "$P/scripts/cw" review 001 2>&1); rc=$?
[ $rc = 0 ] && echo "$o" | grep -q "spec: fail: missing test" && ok "cw review antigravity records spec: fail" || bad "agy review fail (rc=$rc): $o"
# Every Antigravity hook path via hook.py (camelCase JSON, exit 0 + stdout JSON)
agh() { PATH="$T/agbin:$PATH" TMUX="/tmp/agtm,123,0" TMUX_PANE="%9" $H "$1"; }
o=$(printf '{"hookEventName":"SessionStart","cwd":"%s","conversationId":"c1","transcriptPath":"%s/agtr.jsonl"}' "$AGW" "$T" | agh session-start); rc=$?
[ $rc = 0 ] && [ "$o" = "{}" ] && python3 -c "import json; d=json.load(open('$AG/.git/coding-workflow/state/001.json')); assert d['claimed'] and d['builder']=='antigravity' and d['tmux_pane']=='%9'" \
  && ok "agy SessionStart claims ticket with builder=antigravity and prints {}" || bad "agy session-start (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t1","name":"read_file","args":{"Path":"%s/package-lock.json"}}}' "$AGW" "$AGW" | agh read-guard); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny"' "$o" && ok "agy read_file lockfile denies with exit 0 JSON" || bad "agy read lock (rc=$rc): $o"
seq 1 20000 > "$AGW/src/big.txt"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t2","name":"read_file","args":{"Path":"%s/src/big.txt"}}}' "$AGW" "$AGW" | agh read-guard); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny"' "$o" && ok "agy read_file >50KB without range denies with exit 0 JSON" || bad "agy read big (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t3","name":"read_file","args":{"Path":"%s/src/big.txt","StartLine":1,"EndLine":20}}}' "$AGW" "$AGW" | agh read-guard); rc=$?
[ $rc = 0 ] && [ "$o" = "{}" ] && ok "agy read_file with StartLine/EndLine allows" || bad "agy read range (rc=$rc): $o"
rm -f "$AGW/src/big.txt"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t4","name":"edit_file","args":{"Path":"%s/README.md","Target":"a","Replacement":"b"}}}' "$AGW" "$AGW" | agh pre-edit); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny"' "$o" && ok "agy edit_file outside May edit denies with exit 0 JSON" || bad "agy pre-edit scope (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t5","name":"write_file","args":{"Path":"%s/README.md","Content":"x"}}}' "$AGW" "$AG" | agh pre-edit); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny"' "$o" && ok "agy write_file in main checkout denies with exit 0 JSON" || bad "agy pre-edit main (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t6","name":"write_file","args":{"Path":"%s/.git/coding-workflow/state/001.pr.md","Content":"x"}}}' "$AGW" "$AG" | agh pre-edit); rc=$?
[ $rc = 0 ] && [ "$o" = "{}" ] && ok "agy write_file allows 001.pr.md" || bad "agy pre-edit pr.md (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t7","name":"run_command","args":{"CommandLine":"gh pr merge 1"}}}' "$AGW" | agh pre-bash); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny"' "$o" && ok "agy run_command denies gh pr merge with exit 0 JSON" || bad "agy pre-bash merge (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t8","name":"run_command","args":{"CommandLine":"cw pr 001"}}}' "$AGW" | agh pre-bash); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny"' "$o" && ok "agy run_command denies non-canonical cw" || bad "agy pre-bash cw (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t9","name":"run_command","args":{"CommandLine":"python3 \\"/p/scripts/cw\\" pr 001"}}}' "$AGW" | agh pre-bash); rc=$?
[ $rc = 0 ] && [ "$o" = "{}" ] && ok "agy run_command leaves canonical cw unwrapped" || bad "agy pre-bash canon (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","toolCall":{"id":"t10","name":"run_command","args":{"CommandLine":"echo hi"}}}' "$AGW" | agh pre-bash); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="allow" and "[exit $rc]" in d["overwrite"]["CommandLine"]' "$o" \
  && ok "agy run_command rewrites command via overwrite.CommandLine" || bad "agy pre-bash wrap (rc=$rc): $o"
# post-edit + transcript + limit (Budget with Antigravity PLANNER_RESPONSE transcript)
cat > "$T/agtr.jsonl" <<'JSONL'
{"step_index":0,"type":"USER_INPUT","content":"build 001"}
{"step_index":1,"type":"PLANNER_RESPONSE","input_tokens":70000,"output_tokens":30000,"cache_read_tokens":50000,"tool_calls":[{"name":"run_command","args":{"CommandLine":"echo secret_check && echo .env"}}]}
{"step_index":2,"type":"TOOL_RESULT","content":"Command exited with code 0.\n\nCommand output:\nok\n"}
{"step_index":3,"type":"PLANNER_RESPONSE","input_tokens":10000,"output_tokens":5000,"cache_read_tokens":0,"tool_calls":[{"name":"run_command","args":{"CommandLine":"pytest"}}]}
{"step_index":4,"type":"TOOL_RESULT","content":"Command exited with code 1.\n\nCommand output:\n1 failed\n"}
JSONL
o=$(AG_CHECK_RC=1 printf '{"hookEventName":"PostToolUse","cwd":"%s","transcriptPath":"%s/agtr.jsonl","result":"edited","toolCall":{"id":"t11","name":"edit_file","args":{"Path":"%s/src/a.py"}}}' "$AGW" "$T" "$AGW" | AG_CHECK_RC=1 agh post-edit); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert "overwriteResult" in d and "edited" in d["overwriteResult"]' "$o" \
  && ok "agy post-edit surfaces check fast failure via overwriteResult" || bad "agy post-edit fail (rc=$rc): $o"
python3 -c "import sys; sys.path.insert(0,'$P/scripts'); import cwlib as L; L.update('$AG', '001', budget=120000, phase='red', blocked_from=None)"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","transcriptPath":"%s/agtr.jsonl","toolCall":{"id":"t12","name":"run_command","args":{"CommandLine":"ls"}}}' "$AGW" "$T" | agh limit); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="deny" and "blocked-budget" in d["reason"]' "$o" \
  && ok "agy limit gate enforces Budget from PLANNER_RESPONSE transcript with exit 0 JSON deny" || bad "agy limit budget (rc=$rc): $o"
o=$(printf '{"hookEventName":"PreToolUse","cwd":"%s","transcriptPath":"%s/agtr.jsonl","toolCall":{"id":"t13","name":"run_command","args":{"CommandLine":"cw status 001"}}}' "$AGW" "$T" | agh limit); rc=$?
[ $rc = 0 ] && [ "$o" = "{}" ] && ok "agy limit allows cw status" || bad "agy limit status (rc=$rc): $o"
# Stop block on check fail, then pass -> idle_at + waiting, then PreInvocation(0) clears while PreInvocation(1) preserves
python3 -c "import sys; sys.path.insert(0,'$P/scripts'); import cwlib as L; L.update('$AG', '001', phase='red', budget=None, blocked_from=None, waiting=None, idle_at=None)"
o=$(AG_CHECK_RC=1 printf '{"hookEventName":"Stop","cwd":"%s","fullyIdle":true,"continuationActive":false,"transcriptPath":"%s/agtr.jsonl"}' "$AGW" "$T" | AG_CHECK_RC=1 agh stop); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="continue"' "$o" && ok "agy Stop blocks with decision=continue on check fail" || bad "agy stop fail (rc=$rc): $o"
o=$(printf '{"hookEventName":"Stop","cwd":"%s","fullyIdle":true,"continuationActive":false,"transcriptPath":"%s/agtr.jsonl"}' "$AGW" "$T" | agh stop); rc=$?
[ $rc = 0 ] && [ "$o" = "{}" ] && python3 -c "import json; d=json.load(open('$AG/.git/coding-workflow/state/001.json')); assert d.get('idle_at') and d.get('waiting')=='idle_prompt'" \
  && ok "agy Stop pass sets idle_at and waiting=idle_prompt before PR" || bad "agy stop pass (rc=$rc): $o"
printf '{"hookEventName":"PreInvocation","cwd":"%s","invocationNum":1}' "$AGW" | agh prompt >/dev/null
python3 -c "import json; d=json.load(open('$AG/.git/coding-workflow/state/001.json')); assert d.get('waiting')=='idle_prompt'" \
  && ok "agy PreInvocation(invocationNum=1) preserves waiting" || bad "agy preinv 1 cleared waiting"
printf '{"hookEventName":"PreInvocation","cwd":"%s","invocationNum":0}' "$AGW" | agh prompt >/dev/null
python3 -c "import json; d=json.load(open('$AG/.git/coding-workflow/state/001.json')); assert not d.get('waiting') and not d.get('idle_at')" \
  && ok "agy PreInvocation(invocationNum=0) clears waiting and idle_at" || bad "agy preinv 0 kept waiting"
# Antigravity hook crash in stop still emits exit 0 continue JSON (never fails open)
o=$(PYTHONPATH="$P/scripts" python3 -c '
import io, json, sys, runpy
scripts_dir, cwd = sys.argv[1], sys.argv[2]
sys.path.insert(0, scripts_dir)
import cwlib as L
L.load = lambda *a, **k: (_ for _ in ()).throw(RuntimeError("boom"))
sys.argv = [scripts_dir + "/hook.py", "stop"]
sys.stdin = io.StringIO(json.dumps({"hookEventName":"Stop","cwd":cwd}))
sys.stdin.isatty = lambda: False
runpy.run_path(scripts_dir + "/hook.py", run_name="__main__")
' "$P/scripts" "$AGW" 2>/dev/null); rc=$?
[ $rc = 0 ] && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["decision"]=="continue" and "boom" in d["reason"]' "$o" \
  && ok "agy Stop hook crash emits exit 0 continue JSON (never fails open)" || bad "agy stop crash (rc=$rc): $o"
# cw doctor, cw diagnose, cw next (no claude on PATH)
mkdir -p "$T/agsh/bin"; cp "$T/agbin/gh" "$T/agbin/agy" "$T/agsh/bin/"; ln -sf "$(command -v git)" "$T/agsh/bin/git"; ln -sf "$(command -v python3)" "$T/agsh/bin/python3"
o=$(cd "$AG" && HOME="$T/agh" PATH="$T/agsh/bin" python3 "$P/scripts/cw" doctor 2>&1)
echo "$o" | grep -q 'agy CLI:.*1.5.28' && echo "$o" | grep -q 'agy auth: signed in' && echo "$o" | grep -q 'agy hooks:.*loaded' && ! echo "$o" | grep -q 'codex plugin' \
  && ok "cw doctor checks agy CLI, auth and hooks with no claude installed" || bad "agy doctor: $o"
o=$(cd "$AG" && HOME="$T/agh" PATH="$T/agsh/bin" python3 "$P/scripts/cw" diagnose 001 2>&1); rc=$?
[ $rc = 0 ] && B=$(echo "$o" | head -n 1) && [ -f "$B/commands.txt" ] && grep -q 'withheld' "$B/commands.txt" && grep -q 'exit 1: pytest' "$B/commands.txt" \
  && ok "cw diagnose parses Antigravity transcript and withholds .env without claude" || bad "agy diagnose (rc=$rc): $o"
# cw-shim discovers Antigravity plugin dir when CW_PLUGIN_CACHE is unset
mkdir -p "$T/agh/.gemini/config/plugins/code/.antigravity-plugin" "$T/agh/.gemini/config/plugins/code/scripts"
echo '{"name":"code","version":"0.2.99"}' > "$T/agh/.gemini/config/plugins/code/.antigravity-plugin/plugin.json"
printf 'import sys; print("AGY_SHIM", *sys.argv[1:])\n' > "$T/agh/.gemini/config/plugins/code/scripts/cw"
o=$(HOME="$T/agh" env -u CW_PLUGIN_CACHE python3 "$P/scripts/cw-shim" next 2>&1); rc=$?
[ $rc = 0 ] && [ "$o" = "AGY_SHIM next" ] && ok "cw-shim finds Antigravity plugin dir when CW_PLUGIN_CACHE unset" || bad "agy shim (rc=$rc): $o"
# cw next formats skills without /code: for antigravity
AGNX="$T/agnx"; mkdir -p "$AGNX/.code" "$AGNX/docs/specs"; git -C "$AGNX" init -q -b main; echo '{"provider":"antigravity"}' > "$AGNX/.code/config.json"
o=$(cd "$AGNX" && PATH="$T/agsh/bin" python3 "$P/scripts/cw" next 2>&1)
echo "$o" | grep -q '`/grill-with-docs`' && ! echo "$o" | grep -q '/code:' && ok "cw next omits /code: prefix for antigravity" || bad "agy next: $o"
exit $fails
