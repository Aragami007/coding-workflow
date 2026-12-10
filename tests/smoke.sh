#!/usr/bin/env bash
# Fixture-repo checks for hooks, setup and cw. Prints FAIL lines; exit 1 on any.
set -u
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE   # pre-push sets these; the fixture must not touch the real repo
[ -n "${SMOKE_CRASH:-}" ] && exit 3   # simulates a crash before any output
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
printf '# 001: demo\nBlocked by: none\nBuilder: claude\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n- check\n## Must not touch\nx\n## Check\nx\n' > docs/tickets/001-demo.md
git add -A && git commit -qm ticket
python3 "$P/scripts/lint-tickets.py" docs/tickets && ok "ticket lint" || bad "ticket lint"
mkdir -p "$T/lt"
lt() { sed "s/^Builder: claude$/Builder: claude\n$2/" docs/tickets/001-demo.md > "$T/lt/$1-x.md"; }   # $2 = extra header line
rm -f "$T"/lt/*; lt 011 "Effort: hgih"
o=$(python3 "$P/scripts/lint-tickets.py" "$T/lt" 2>&1); [ $? -ne 0 ] && echo "$o" | grep -q "011-x.md" && echo "$o" | grep -q hgih && ok "lint rejects Effort: hgih naming file and value" || bad "lint bad Effort: $o"
rm -f "$T"/lt/*; lt 012 "Effort: xhigh"; cp docs/tickets/001-demo.md "$T/lt/013-y.md"; sed -i 's/^# 001/# 013/' "$T/lt/013-y.md"
python3 "$P/scripts/lint-tickets.py" "$T/lt" && ok "lint accepts xhigh and no Effort line" || bad "lint rejected valid Effort"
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
rm "$W/.zshrc"; echo z >> "$W/README.md"
expect "stop blocks edited tracked file outside May edit" 2 sh -c "echo '{\"cwd\":\"$W\"}' | $H stop"
git -C "$W" checkout -q -- .; rm -f "$W/src/ok.py" "$W/README.md"
# review base: derived, stable across restarts
st() { python3 -c "import json,subprocess;d=subprocess.check_output(['git','-C','$T','rev-parse','--path-format=absolute','--git-common-dir'],text=True).strip();print(json.load(open(d+'/coding-workflow/state/$1.json')).get('$2',''))"; }
base0=$(git -C "$W" merge-base main HEAD)
echo "{\"cwd\":\"$W\"}" | $H session-start
[ "$(st 001 start_commit)" = "$base0" ] && ok "session-start stores the derived base" || bad "start_commit is not the merge-base: $(st 001 start_commit)"
echo "X = 2" > "$W/src/new.py"; git -C "$W" add -A; git -C "$W" commit -qm work
echo "{\"cwd\":\"$W\"}" | $H session-start
[ "$(st 001 start_commit)" = "$base0" ] && ok "restart keeps the review base" || bad "restart moved start_commit to $(st 001 start_commit)"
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
printf '# 006: stacked\nBlocked by: #001\nBuilder: claude\n## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' > "$T/docs/tickets/006-stacked.md"
git -C "$T" worktree add -q -b ticket/006 .worktrees/ticket-006 ticket/001; git -C "$T/.worktrees/ticket-006" commit -q --allow-empty -m s6
[ "$(cd "$T" && python3 "$P/scripts/cw" status base 006)" = "$(git -C "$T" rev-parse ticket/001)" ] && ok "stacked ticket's base is the blocker branch" || bad "stacked base: $(cd "$T" && python3 "$P/scripts/cw" status base 006)"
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
# CI and pre-push fail on a smoke crash
cmd=$(grep 'smoke.sh' "$P/.github/workflows/ci.yml" | sed "s/.*run: //; s#/tmp/smoke.txt#$T/smoke.txt#g")
expect "CI command fails when smoke.sh crashes" 1 sh -c "cd $P && SMOKE_CRASH=1 bash -c '$cmd'"
expect "pre-push fails when smoke.sh crashes" 1 sh -c "cd $P && SMOKE_CRASH=1 bash .githooks/pre-push"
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
# cw start: model, effort, advisor, preflight (stub claude prints args and env)
mkdir -p "$T/bin"; printf '#!/bin/sh\necho "ARGS: $*"\necho "EFFORT_ENV=${CLAUDE_CODE_EFFORT_LEVEL-unset}"\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
tk() { printf '# %s: t\nBlocked by: none\nBuilder: %s\n%sEffort_PLACEHOLDER## Data shape\nx\n## Delivers\nx\n## May edit\n- src/\n## Must not touch\nx\n## Check\nx\n' "$1" "$2" "" | sed "s/Effort_PLACEHOLDER/$3/" > "$T/docs/tickets/$1-t.md"; }
tk 002 claude 'Effort: high\n'; tk 003 codex ''; tk 004 claude 'Effort: turbo\n'; tk 005 claude ''
cws() { (cd "$T" && PATH="$T/bin:$PATH" "$@" python3 "$P/scripts/cw" start $N $F 2>&1); }
N=002 F=--same-vendor-review o=$(cws env CLAUDE_CODE_EFFORT_LEVEL=max | grep ARGS)
[ "$o" = "ARGS: --model sonnet --effort high --advisor opus /code:build 002 --same-vendor-review" ] && ok "claude ticket: sonnet, effort high, advisor opus, flag forwarded" || bad "claude ticket args: $o"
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
