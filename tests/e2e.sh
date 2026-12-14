#!/usr/bin/env bash
# bash tests/e2e.sh stub|real: the whole workflow on a fixture repo with a bare remote, plugin from this checkout.
#   stub: offline and CI-safe. Stub claude, gh, node, uv and git-push logging record their arguments.
#   real: real claude (and Codex review) and network; run by hand before each release. gh stays a stub,
#         because the fixture remote is a local bare repo. The fixture runs with permissions bypassed.
# Prints ok/FAIL lines; exit 1 on any FAIL.
set -u
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE CLAUDE_CODE_DISABLE_ADVISOR_TOOL DISABLE_TELEMETRY CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC
stage=${1:-}
case $stage in stub | real) ;; *) echo "usage: bash tests/e2e.sh stub|real" >&2; exit 2 ;; esac
P=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) || exit 1; trap 'rm -rf "$T"' EXIT
trap 'trap - EXIT; echo; echo "interrupted; fixture kept: $T"; exit 130' INT TERM
fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=1; }
eq()  { [ "$2" = "$3" ] && ok "$1" || bad "$1 (got: $2 / want: $3)"; }   # name got want

export GIT_AUTHOR_NAME=e2e GIT_AUTHOR_EMAIL=e2e@example.com GIT_COMMITTER_NAME=e2e GIT_COMMITTER_EMAIL=e2e@example.com
export GHSTUB=$T/gh CALLS=$T/calls.log CW_PLUGIN_CACHE=$T/nocache
mkdir -p "$T/bin" "$GHSTUB"; : > "$CALLS"
REAL_GIT=$(command -v git); REAL_CLAUDE=$(command -v claude || true); export REAL_GIT

# stub gh: auth ok; pr list/create/edit/view keep their state in $GHSTUB/prs (labels, auto-merge, mergeStateStatus included);
# pr checks pops a scripted queue ($GHSTUB/checks.q); `gh __queue` is the merge queue: the automerge workflow, the three gates
# (main's .code scripts against the PR's files) and GitHub's auto-merge, which merges an armed, green, up-to-date PR into the bare remote's main
cat > "$T/bin/gh" <<'PY'
#!/usr/bin/env python3
import json, os, shutil, subprocess, sys
D, a = os.environ["GHSTUB"], sys.argv[1:]
open(os.environ["CALLS"], "a").write("gh " + " ".join(a) + "\n")
try: prs = json.load(open(D + "/prs"))
except OSError: prs = []
def save(): json.dump(prs, open(D + "/prs", "w"))
def opt(k): return a[a.index(k) + 1] if k in a else None
def git(*x, cwd=None): return subprocess.run([os.environ["REAL_GIT"], *x], capture_output=True, text=True, cwd=cwd)
def pr_no(n): return next((p for p in prs if str(p["number"]) == str(n)), None)
def merge_state(p):  # GitHub's mergeStateStatus: BEHIND when main has commits the head lacks
    r = git("--git-dir", os.environ["REMOTE"], "merge-base", "--is-ancestor", "refs/heads/main", "refs/heads/" + p["headRefName"])
    return "CLEAN" if r.returncode == 0 else "BEHIND"
def labels(p): return [x["name"] for x in p["labels"]]
if a[:2] == ["auth", "status"]: print("Logged in to github.com account t (/h/.config/gh/hosts.yml)")
elif a[:2] == ["label", "list"]:
    try: print(json.dumps([{"name": n} for n in json.load(open(D + "/labels"))]))
    except OSError: print("[]")
elif a[:2] == ["label", "create"]:
    try: have = json.load(open(D + "/labels"))
    except OSError: have = []
    json.dump(have + [a[2]], open(D + "/labels", "w"))
elif a[:2] == ["pr", "list"]:
    st = opt("--state") or "open"
    tip = lambda h: subprocess.run(["git", "rev-parse", "refs/heads/" + h], capture_output=True, text=True).stdout.strip()
    print(json.dumps([dict(p, headRefOid=tip(p["headRefName"]), mergeStateStatus=merge_state(p) if p["state"] == "OPEN" else "UNKNOWN") for p in reversed(prs)  # newest first, as gh lists them
                      if (not opt("--head") or p["headRefName"] == opt("--head")) and (st == "all" or p["state"] == st.upper()) and (not opt("--base") or p["baseRefName"] == opt("--base"))]))
elif a[:2] == ["pr", "create"]:
    n = len(prs) + 1
    prs.append({"number": n, "state": "OPEN", "headRefName": opt("--head"), "title": opt("--title"), "baseRefName": opt("--base"), "reviewDecision": "",
                "labels": [], "autoMerge": False, "url": f"https://github.com/o/r/pull/{n}"})
    save(); open(D + f"/body{n}", "w").write(open(opt("--body-file")).read()); print(prs[-1]["url"])
elif a[:2] == ["pr", "edit"]:
    p = pr_no(a[2]) or {}
    if "--body-file" in a: open(D + f"/body{a[2]}", "w").write(open(opt("--body-file")).read())
    if opt("--base"): p["baseRefName"] = opt("--base")
    if opt("--add-label"): p["labels"] = [x for x in p["labels"] if x["name"] != opt("--add-label")] + [{"name": opt("--add-label")}]
    if opt("--remove-label"): p["labels"] = [x for x in p["labels"] if x["name"] != opt("--remove-label")]
    save()
elif a[:2] == ["pr", "view"] and opt("--json") not in (None, "body"):
    p = pr_no(a[2]); extra = {"mergeStateStatus": merge_state(p), "mergeable": "MERGEABLE", "autoMergeRequest": {"mergeMethod": "MERGE"} if p["autoMerge"] else None}
    print(json.dumps({k: extra[k] if k in extra else p.get(k) for k in opt("--json").split(",")}))
elif a[:2] == ["pr", "view"]: sys.stdout.write(open(D + f"/body{a[2]}").read() if os.path.exists(D + f"/body{a[2]}") else "")
elif a[:2] == ["pr", "merge"]:  # the arm and disarm calls of the automerge workflow
    pr_no(a[2])["autoMerge"] = "--disable-auto" not in a; save()
elif a == ["__queue"]:
    R = os.environ["REMOTE"]
    def gates(p):
        work = D + "/ci"; shutil.rmtree(work, ignore_errors=True); body = D + f"/body{p['number']}"
        git("clone", "-q", R, work); git("checkout", "-q", "--detach", "origin/" + p["headRefName"], cwd=work); git("worktree", "add", "-q", "--detach", "trusted", "origin/main", cwd=work)
        for cmd, text in ((["check-version.sh", "origin/main"], ""), (["check-spec-compliance.sh", p["headRefName"], "origin/main", "-"], open(body).read() if os.path.exists(body) else ""),
                          (["check-blockers.sh", p["headRefName"]], "")):
            r = subprocess.run(["bash", "trusted/.code/" + cmd[0], *cmd[1:]], cwd=work, capture_output=True, text=True, input=text)
            if r.returncode:
                open(D + "/gates.log", "a").write(f"{p['headRefName']}: {cmd[0]} failed: {r.stderr.strip() or r.stdout.strip()}\n"); return False
        return True
    for p in prs:  # automerge.yml: ticket PRs into main are armed unless held; a stacked PR never is
        if p["state"] == "OPEN" and p["headRefName"].startswith("ticket/"): p["autoMerge"] = p["baseRefName"] == "main" and "hold" not in labels(p)
    for p in prs:
        if p["state"] == "OPEN" and p["autoMerge"] and merge_state(p) == "CLEAN" and gates(p):
            work = D + "/merge"; shutil.rmtree(work, ignore_errors=True); git("clone", "-q", R, work)
            m = git("merge", "-q", "--no-ff", "-m", f"Merge pull request #{p['number']} from {p['headRefName']}", "origin/" + p["headRefName"], cwd=work)
            if m.returncode or git("push", "-q", "origin", "HEAD:main", cwd=work).returncode: sys.exit("stub gh: the merge failed: " + m.stderr + m.stdout)
            p["state"] = "MERGED"
            v = json.loads(git("--git-dir", R, "show", "main:.claude-plugin/plugin.json").stdout)["version"]
            open(D + "/merged.log", "a").write(f"{p['headRefName']} {v}\n")
    save()
elif a[:2] == ["pr", "checks"]:
    q = open(D + "/checks.q").read().splitlines()
    if len(q) > 1: open(D + "/checks.q", "w").write("\n".join(q[1:]) + "\n")
    print(q[0]); sys.exit(1 if "fail" in q[0] else 0)
elif a[:2] == ["run", "view"]: print("test\tRun tests\t2026-12-11T10:00:00Z ##[error]Process completed with exit code 1.")
elif a[:2] == ["run", "rerun"]: pass
else: sys.exit(1)
PY
printf '#!/bin/sh\nif [ "$1" = push ]; then echo "git $*" >> "%s"; fi\nexec %s "$@"\n' "$CALLS" "$REAL_GIT" > "$T/bin/git"   # logs pushes
printf '#!/bin/sh\nexec python3 "%s/scripts/cw" "$@"\n' "$P" > "$T/bin/cw"   # bare `cw` (the shim) runs this checkout, also inside claude
chmod +x "$T/bin/gh" "$T/bin/git" "$T/bin/cw"

if [ "$stage" = stub ]; then
  export HOME=$T/home
  comp=$HOME/.claude/plugins/cache/openai-codex/codex/1.0.0/scripts/codex-companion.mjs
  mkdir -p "$(dirname "$comp")"; : > "$comp"
  printf '#!/bin/sh\necho "cwd=$PWD effort_env=${CLAUDE_CODE_EFFORT_LEVEL-unset} args=$*" >> "%s/claude.log"\n' "$T" > "$T/bin/claude"
  cat > "$T/nodejson.py" <<'PYJ'   # the Codex companion's structured result: its last next_steps entry is $SPEC_OUT
import json, os
print(json.dumps({"review": "Adversarial Review", "result": {"verdict": "approve", "summary": "stub", "findings": [{"severity": "low", "title": "stub finding", "file": "src/x.py", "line_start": 1, "body": "stub body"}], "next_steps": [os.environ.get("SPEC_OUT") or "spec: pass"]}}))
PYJ
  cat > "$T/bin/node" <<NODE
#!/bin/sh
echo "node cwd=\$PWD args=\$*" >> "$CALLS"
case "\$*" in *adversarial-review*) python3 "$T/nodejson.py"; exit 0;; esac
case "\$2" in
  task) mkdir -p tests/textstats; echo '# by the codex stub' > tests/textstats/test_words.py; echo '{"jobId":"task-e2e","status":"queued"}'; exit 0;;
  status) echo '{"job":{"id":"task-e2e","status":"completed"}}'; exit 0;;
  result) echo '{"storedJob":{"result":{"rawOutput":"CODEX REPORT"}}}'; exit 0;;
esac
echo "REVIEW OUT"
NODE
  printf '#!/bin/sh\nexit 0\n' > "$T/bin/uv"   # no network: setup.py and cw start only run uv lock/sync
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/codex"
  chmod +x "$T/bin/claude" "$T/bin/node" "$T/bin/uv" "$T/bin/codex"
else
  [ -n "$REAL_CLAUDE" ] || { echo "FAIL claude not found on PATH" >&2; exit 1; }
  # first, while gh and claude on PATH are still the real ones: a moved sandbox boundary would fail the build below
  python3 "$P/scripts/cw" doctor --sandbox || { echo "e2e real: FAIL cw doctor --sandbox"; exit 1; }
  echo "fixture: $T   (watch: tail -f $T/claude.json)"
fi
export PATH=$T/bin:$PATH
if [ "$stage" = real ]; then
  # cw start execs `claude --model .. --effort .. --advisor .. "/code:build N"`; run that call headless, plugin from this checkout.
  # The wrapper sits in its own dir, on PATH only for cw start, and drops that dir before exec: REAL_CLAUDE may be a
  # dispatcher that looks `claude` up on PATH again (omarchy agent-accounts), which would find this wrapper and loop.
  mkdir -p "$T/cbin"
  printf '#!/bin/sh\n[ -z "$CW_E2E_WRAPPED" ] || { echo "e2e: claude wrapper re-entered" >&2; exit 97; }\nexport CW_E2E_WRAPPED=1 PATH="%s"\nexec "%s" -p --plugin-dir "%s" --permission-mode bypassPermissions --output-format stream-json --verbose "$@" > "%s/claude.json" 2> "%s/claude.err"\n' \
    "$PATH" "$REAL_CLAUDE" "$P" "$T" "$T" > "$T/cbin/claude"   # events to their own file, apart from cw's messages
  chmod +x "$T/cbin/claude"
fi

R=$T/textstats; REMOTE=$T/remote.git; export REMOTE
cw()   { (cd "$R" && python3 "$P/scripts/cw" "$@" $([ "$1" = review ] && echo --cross-vendor) 2>&1); }   # the review steps test the Codex route
st()   { python3 -c "import json,sys;print(json.load(open(sys.argv[1] + '/.git/coding-workflow/state/' + sys.argv[2] + '.json')).get(sys.argv[3], ''))" "$R" "$1" "$2"; }
E2E_TIMEOUT=${E2E_TIMEOUT:-1200}   # seconds for `cw start NNN`
case $E2E_TIMEOUT in '' | *[!0-9]*) echo "E2E_TIMEOUT must be whole seconds, got: $E2E_TIMEOUT" >&2; exit 2 ;; esac
run_start() { # NNN: cw start under E2E_TIMEOUT, in its own session so one kill takes claude and all it started; exit 124 on timeout
  local rc
  (cd "$R" && python3 -c '
import os, signal, subprocess, sys
p = None
def stop(*_):
    try: os.killpg(p.pid, signal.SIGKILL)
    except (OSError, AttributeError): pass
signal.signal(signal.SIGTERM, lambda *_: (stop(), sys.exit(143)))
try:
    p = subprocess.Popen([sys.executable, sys.argv[2], "start", sys.argv[3]], stderr=subprocess.STDOUT, start_new_session=True)
    sys.exit(p.wait(int(sys.argv[1])))
except subprocess.TimeoutExpired: stop(); p.wait(); sys.exit(124)
except KeyboardInterrupt: stop(); sys.exit(130)
' "$E2E_TIMEOUT" "$P/scripts/cw" "$1"); rc=$?
  [ $rc = 124 ] && pkill -9 -f -- "(claude|node|uv|hook\.py).*$T/" 2>/dev/null   # anything that left the session
  return $rc
}
timed_out_report() {
  echo "e2e real: FAIL timed out after ${E2E_TIMEOUT}s (fixture kept: $T)"
  echo "--- cw start output"; tail -n 20 "$T/start.out" 2>/dev/null
  echo "--- claude stderr"; tail -n 20 "$T/claude.err" 2>/dev/null
}
tree() { (cd "$R" && find . -path ./.git -prune -o -type f -print | sort | xargs md5sum | md5sum); }
ticket() { # NNN title blocked-by builder effort-line
  printf '# %s: %s\nBlocked by: %s\nBuilder: %s\n%sSpec: docs/specs/textstats.md\n## Data shape\n`word_count(text: str) -> int` in src/textstats/words.py.\n## Delivers\n- `word_count` counts whitespace-separated words, with a test in tests/textstats/test_words.py.\n## May edit\n- src/textstats/words.py\n- tests/textstats/test_words.py\n## Must not touch\n- everything else\n## Check\n- `./check full` passes.\n' "$1" "$2" "$3" "$4" "$5" > "$R/docs/tickets/$1-$2.md"
}

# 1. setup on a new repo, then --refresh is a no-op
git init -q -b main "$R"; git init -q --bare -b main "$REMOTE"; git -C "$R" remote add origin "$REMOTE"
(cd "$R" && python3 "$P/scripts/setup.py" textstats >/dev/null) && [ -x "$R/check" ] && [ -d "$R/src/textstats" ] && grep -qx '.worktrees/' "$R/.gitignore" && ok "setup.py textstats sets up a new repo" || bad "setup.py textstats"
before=$(tree); out=$(cd "$R" && python3 "$P/scripts/setup.py" --refresh); rc=$?
[ $rc = 0 ] && [ -z "$out" ] && [ "$before" = "$(tree)" ] && ok "setup.py --refresh is a no-op" || bad "setup.py --refresh changed something: $out"

# 2. spec and two tickets pass the ticket lint
printf '# textstats\nCount words in a text.\n' > "$R/docs/specs/textstats.md"
if [ "$stage" = real ]; then e1="Effort: low
"; else e1="Effort: high
"; fi
ticket 001 words none claude "$e1"; ticket 002 lines '#001' codex ""
(cd "$R" && python3 .code/lint-tickets.py docs/tickets) && ok "spec and tickets pass the ticket lint" || bad "ticket lint"
mkdir -p "$R/.claude-plugin"; printf '{"name": "textstats", "version": "0.2.12"}\n' > "$R/.claude-plugin/plugin.json"   # cw pr sets the version from main's
git -C "$R" add -A; git -C "$R" commit -qm "textstats: setup, spec, tickets"; git -C "$R" push -q origin main

if [ "$stage" = real ]; then
  # the whole build, headless: cw start launches claude (wrapper above) with /code:build 001
  echo '[{"name":"test","bucket":"pass","link":"https://github.com/o/r/actions/runs/1/job/1"}]' > "$GHSTUB/checks.q"   # gh is a stub here: step 8 sees one passing check
  (export PATH="$T/cbin:$PATH"; run_start 001) > "$T/start.out"
  if [ $? = 124 ]; then trap - EXIT; timed_out_report; exit 1; fi
  eq "state reaches phase=ci-pass" "$(st 001 phase)" ci-pass
  eq "state has check=pass" "$(st 001 check)" pass
  W=$R/.worktrees/ticket-001
  bad_files=$(python3 - "$P" "$R" <<'PY'
import subprocess, sys
sys.path.insert(0, sys.argv[1] + "/scripts"); import cwlib as L
root = sys.argv[2]; pats = L.may_edit(root, "001")
files = subprocess.run(["git", "diff", "--name-only", "--no-renames", "main...ticket/001"], cwd=root, capture_output=True, text=True).stdout.split()
sh = lambda *a: subprocess.run(["git", *a], cwd=root, capture_output=True, text=True).stdout
base = sh("merge-base", "main", "ticket/001").strip(); pj = ".claude-plugin/plugin.json"
ok = lambda f: L.allowed(f, pats, "001", root) or (f == pj and L.version_only(sh("show", f"{base}:{pj}"), sh("show", f"ticket/001:{pj}")))  # cw pr's version commit is in scope
print(" ".join(f for f in files if not ok(f)) if files else "no commits")
PY
  )
  [ -z "$bad_files" ] && ok "commit touches only May edit files" || bad "files outside May edit: $bad_files"
  [ "$(grep -c '^gh pr create' "$CALLS")" = 1 ] && ok "one PR created" || bad "PR creates: $(grep -c '^gh pr create' "$CALLS")"
  # claude.json is stream-json: one event per line, the last one of type "result" has the outcome
  result() { python3 -c "import json,sys
r={}
for l in open(sys.argv[1]):
    try: e=json.loads(l)
    except ValueError: continue
    if e.get('type')=='result': r=e
$1" "$T/claude.json" 2>/dev/null; }
  result "print('cost: \$%s' % r['total_cost_usd'] if 'total_cost_usd' in r else 'cost: n/a')" || echo "cost: n/a"
  if [ $fails = 0 ]; then echo "e2e real: pass"; exit 0; fi
  # keep the fixture for debugging and say why claude stopped
  trap - EXIT
  echo "e2e real: FAIL   (fixture kept: $T)"
  echo "--- cw start output"; tail -n 20 "$T/start.out" 2>/dev/null
  echo "--- claude stderr"; tail -n 20 "$T/claude.err" 2>/dev/null
  echo "--- claude result"
  result "[print(k+':',str(r.get(k))[:600]) for k in ('subtype','is_error','num_turns','duration_ms','result')] if r else sys.exit(1)" || tail -c 1500 "$T/claude.json" 2>/dev/null || echo "(no claude.json)"
  exit $fails
fi

# a later commit on origin, so cw start has to take a fresh base
git clone -q "$REMOTE" "$T/other" && git -C "$T/other" commit -q --allow-empty -m "later" && git -C "$T/other" push -q origin main || bad "fixture: later commit on origin"
M=$(git --git-dir="$REMOTE" rev-parse main)
[ "$M" != "$(git -C "$R" rev-parse main)" ] && ok "fixture: origin/main is ahead of local main" || bad "fixture: origin/main did not advance"

# 3. cw start 001: fresh base, worktree, advisor
CLAUDE_CODE_EFFORT_LEVEL=max cw start 001 >/dev/null
W1=$R/.worktrees/ticket-001
eq "start 001: ticket/001 is the fresh base" "$(git -C "$R" rev-parse ticket/001)" "$M"
eq "start 001: local main fast-forwarded" "$(git -C "$R" rev-parse main)" "$M"
eq "start 001: claude launched in the worktree with advisor" "$(tail -n1 "$T/claude.log")" "cwd=$W1 effort_env=unset args=--model sonnet --effort high --advisor opus /code:build 001"
mkdir -p "$W1/src/textstats" "$W1/tests/textstats"; echo 'def word_count(text): return len(text.split())' > "$W1/src/textstats/words.py"
git -C "$W1" add -A; git -C "$W1" commit -qm "001: word_count"; C1=$(git -C "$W1" rev-parse HEAD)

# 4. cw start 002 before 001 merges: stacked, no advisor
cw start 002 >/dev/null
W2=$R/.worktrees/ticket-002
eq "start 002: bases on ticket/001" "$(git -C "$R" rev-parse ticket/002)" "$C1"
eq "start 002: no advisor" "$(tail -n1 "$T/claude.log")" "cwd=$W2 effort_env=unset args=--model sonnet --effort medium /code:build 002"

# 5. cw review 001 hands the derived base to the Codex companion, in one call
out=$(cw review 001)
eq "review 001: one companion call" "$(grep -c '^node' "$CALLS")" 1
grep '^node' "$CALLS" | grep -q "^node cwd=$W1 args=$comp adversarial-review --json --wait --base $M Code review and spec compliance check" && ok "review 001: the derived base and the one focus (code review and spec compliance)" || bad "review call: $(grep '^node' "$CALLS")"
echo "$out" | grep -q 'stub finding' && ok "review 001 prints the findings" || bad "review output: $out"
eq "review 001: spec verdict recorded as pass" "$(st 001 spec_verdict)" pass

# 6. cw pr 001: auth first, push without -u, one PR; a rerun creates nothing
mkdir -p "$R/.git/coding-workflow/state"; printf 'Summary\n' > "$R/.git/coding-workflow/state/001.pr.md"
: > "$CALLS"; cw pr 001 >/dev/null; rc1=$?; cw pr 001 >/dev/null; rc2=$?
eq "pr 001: both runs exit 0" "$rc1 $rc2" "0 0"
a=$(grep -n '^gh auth status' "$CALLS" | head -n1 | cut -d: -f1); p=$(grep -n '^git push' "$CALLS" | head -n1 | cut -d: -f1)
[ -n "$a" ] && [ -n "$p" ] && [ "$a" -lt "$p" ] && ok "pr 001: gh auth is checked before the push" || bad "auth/push order: auth line '$a', push line '$p'"
eq "pr 001: pushes the validated commit, no -u" "$(grep "^git push" "$CALLS" | sort -u)" "git push origin $(git -C "$R" rev-parse ticket/001):refs/heads/ticket/001"
eq "pr 001: branch is on the remote, one commit above the build" "$(git --git-dir="$REMOTE" rev-parse ticket/001~1)" "$C1"
eq "pr 001: the PR branch holds main's version plus one patch" "$(git --git-dir="$REMOTE" show ticket/001:.claude-plugin/plugin.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])')" 0.2.13
eq "pr 001: one PR after two runs" "$(grep -c '^gh pr create' "$CALLS")" 1
eq "pr 001: the body carries one Spec compliance: pass line, written by cw" "$(grep -cE '^Spec compliance: pass [0-9a-f]{40}$' "$R/.git/coding-workflow/state/001.pr.md")" 1
grep '^gh pr create' "$CALLS" | grep -q -- '--base main --head ticket/001 --title 001: words ' && ok "pr 001: base main, head ticket/001, titled from the ticket" || bad "pr create args: $(grep '^gh pr create' "$CALLS")"

# 7. merge 001: cw clean removes its worktree; 002's base is the merge-base with main
git -C "$R" merge -q --no-ff ticket/001 -m "Merge ticket/001"; sed -i 's/"OPEN"/"MERGED"/' "$GHSTUB/prs"
out=$(cw clean)
[ ! -d "$W1" ] && echo "$out" | grep -q 'removed ticket-001' && ! git -C "$R" rev-parse -q --verify ticket/001 >/dev/null && ok "clean removes the merged worktree and branch" || bad "clean: $out"
[ -d "$W2" ] && echo "$out" | grep -q 'keep ticket-002' && ok "clean keeps the unmerged ticket" || bad "clean 002: $out"
eq "codex 002: cw codex builds the Codex ticket and prints the report" "$(cw codex 002)" "CODEX REPORT"
grep -q "^node cwd=$W2 args=$comp task --background --write --json # 002: lines" "$CALLS" && [ -f "$W2/tests/textstats/test_words.py" ] && ok "codex 002: the task ran in its worktree with the ticket as the brief" || bad "codex 002 call: $(grep '^node' "$CALLS")"
eq "codex 002: the job id is recorded" "$(st 002 codex_job)" task-e2e
git -C "$W2" add tests; git -C "$W2" commit -qm "002: work"
eq "status base 002: merge-base with main" "$(cw status base 002)" "$C1"

# 7a. restack: 001 merged (its local branch is gone), so stacked 002 is rebased onto origin/main and pushed (lease) before its PR
git -C "$R" push -q origin main; mkdir -p "$R/.git/coding-workflow/state"; cw status set 002 phase=green >/dev/null
out=$(cw restack 002); rc=$?
eq "restack 002: exits 0" "$rc" 0
eq "restack 002: only its own commit and the version commit sit on origin/main" "$(git -C "$W2" log --format=%s origin/main..HEAD | tr '\n' '|')" "Version 0.2.14|002: work|"
eq "restack 002: branch pushed to the remote" "$(git --git-dir="$REMOTE" rev-parse ticket/002)" "$(git -C "$W2" rev-parse HEAD)"
eq "restack 002: one leased push, to ticket/002 only" "$(grep '^git push --no-follow-tags' "$CALLS")" "git push --no-follow-tags --force-with-lease=refs/heads/ticket/002: origin ticket/002:ticket/002"
eq "restack 002: phase unchanged" "$(st 002 phase)" green

# 7b. CI after the PR opens (step 8 of the build skill): the stub gh scripts the check results, the commands are the ones the skill runs
printf 'Summary\n' > "$R/.git/coding-workflow/state/002.pr.md"; cw pr 002 >/dev/null
ci()  { (cd "$R" && CW_CI_POLL=0.05 python3 "$P/scripts/cw" ci 002 2>/dev/null); }
cq()  { : > "$GHSTUB/checks.q"; for b in "$@"; do echo "[{\"name\":\"test\",\"bucket\":\"$b\",\"link\":\"https://github.com/o/r/actions/runs/555/job/7\"}]" >> "$GHSTUB/checks.q"; done; }
cq pending pass; eq "ci: pending then pass prints pass" "$(ci)" pass
eq "ci: pass sets phase=ci-pass" "$(st 002 phase)" ci-pass
cq fail; eq "ci: fail prints fail" "$(ci)" fail
eq "ci: --log names the run and keeps the error line" "$(cd "$R" && python3 "$P/scripts/cw" ci 002 --log | tr '\n' '|')" "== run 555: test|##[error]Process completed with exit code 1.|"
cw status set 002 ci_failed= ci_rerun=wait >/dev/null; gh run rerun 555 --failed >/dev/null; cq fail pending pass   # flaky: local checks pass, the job is rerun on the same commit; the old attempt shows first
eq "ci: flaky, rerun, pass" "$(ci)" pass
cw status set 002 ci_failed= phase=pr >/dev/null; cq fail
eq "ci: first failing commit" "$(ci)" fail; git -C "$W2" commit -q --allow-empty -m "002: ci fix 1"; cw pr 002 >/dev/null
eq "ci: fix 1 fails too" "$(ci)" fail; eq "ci: still ci after 2 failing commits" "$(st 002 phase)" ci
git -C "$W2" commit -q --allow-empty -m "002: ci fix 2"; cw pr 002 >/dev/null
eq "ci: fix 2 fails too" "$(ci)" fail; eq "ci: 2 failed fix attempts end in blocked-ci" "$(st 002 phase)" blocked-ci
eq "ci: the fix commits went to the one PR" "$(grep -c '^gh pr create' "$CALLS")" 2

# 7c. a ticket whose reviewer says `spec: fail`: fixing, then blocked-review after 1 fix attempt, and its PR never gets a pass line
ticket 004 specfail none claude ""; git -C "$R" add -A; git -C "$R" commit -qm "004: ticket"; git -C "$R" push -q origin main
cw start 004 >/dev/null; W4=$R/.worktrees/ticket-004
mkdir -p "$W4/src/textstats"; fixcommit() { echo "def a(): return $1" > "$W4/src/textstats/words.py"; git -C "$W4" add -A; git -C "$W4" commit -qm "004: try $1"; }
fixcommit 0; export SPEC_OUT='spec: fail: the ticket asks for a test'
cw review 004 >/dev/null; eq "spec fail: phase=fixing" "$(st 004 phase)" fixing
fixcommit 1; out=$(cw review 004); eq "spec fail: 1 failed fix attempt ends in blocked-review" "$(st 004 phase)" blocked-review
echo "$out" | grep -q 'the ticket asks for a test' && ok "spec fail: the reasons are printed" || bad "spec fail output: $out"
printf 'Summary\n' > "$R/.git/coding-workflow/state/004.pr.md"; cw pr 004 >/dev/null
grep -qx 'Spec compliance: fail: the ticket asks for a test' "$R/.git/coding-workflow/state/004.pr.md" && ! grep -q '^Spec compliance: pass' "$R/.git/coding-workflow/state/004.pr.md" && ok "spec fail: its PR body has the fail line and never a pass line" || bad "004 body: $(cat "$R/.git/coding-workflow/state/004.pr.md")"
unset SPEC_OUT

# 7d. sync: ticket 005's PR is left behind when another merge raises main's version; cw sync merges main in, sets main's version plus one, pushes with no force
ticket 005 synced none claude ""; git -C "$R" add -A; git -C "$R" commit -qm "005: ticket"; git -C "$R" push -q origin main
cw start 005 >/dev/null; W5=$R/.worktrees/ticket-005
mkdir -p "$W5/src/textstats"; echo 'def c(): return 5' > "$W5/src/textstats/words.py"; git -C "$W5" add -A; git -C "$W5" commit -qm "005: work"
cw review 005 >/dev/null; printf 'Summary\n' > "$R/.git/coding-workflow/state/005.pr.md"; cw pr 005 >/dev/null; cw status set 005 phase=pr >/dev/null
eq "pr 005: the PR branch holds main's version plus one patch" "$(git --git-dir="$REMOTE" show ticket/005:.claude-plugin/plugin.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])')" 0.2.14
sed -i 's/"version": "[0-9.]*"/"version": "0.2.20"/' "$R/.claude-plugin/plugin.json"; mkdir -p "$R/src/textstats"; echo 'x = 1' > "$R/src/textstats/other.py"
git -C "$R" add -A; git -C "$R" commit -qm "another merge: version 0.2.20"; git -C "$R" push -q origin main
: > "$CALLS"; out=$(cw sync 005); rc=$?
eq "sync 005: exits 0" "$rc" 0
eq "sync 005: the pushed tip is the local merge commit" "$(git --git-dir="$REMOTE" rev-parse ticket/005)" "$(git -C "$W5" rev-parse HEAD)"
eq "sync 005: main is merged in (two parents)" "$(git -C "$W5" rev-list --parents -n1 HEAD | wc -w)" 3
eq "sync 005: the version is main's plus one patch" "$(git --git-dir="$REMOTE" show ticket/005:.claude-plugin/plugin.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])')" 0.2.21
eq "sync 005: one push, of the merge commit to ticket/005, no force" "$(grep '^git push' "$CALLS")" "git push --no-follow-tags origin $(git -C "$W5" rev-parse HEAD):refs/heads/ticket/005"
: > "$CALLS"; tip=$(git -C "$W5" rev-parse HEAD); out=$(cw sync)
eq "sync: a second run changes no tip and pushes nothing" "$(git -C "$W5" rev-parse HEAD) $(grep -c '^git push' "$CALLS")" "$tip 0"
echo "$out" | grep -q '004: skipped: phase is blocked-review' && echo "$out" | grep -q '005: up to date' && ok "sync: skips a blocked ticket with its reason, finds 005 up to date" || bad "sync all: $out"

# 7e. the merge queue: two parallel tickets and one stacked ticket reach pr and merge by themselves (nothing here merges a PR by hand)
qticket() { # NNN slug blocked-by: a ticket that writes its own file, so parallel tickets never conflict
  printf '# %s: %s\nBlocked by: %s\nBuilder: claude\nSpec: docs/specs/textstats.md\n## Data shape\n`%s() -> int` in src/textstats/%s.py.\n## Delivers\n- `%s` returns 1.\n## May edit\n- src/textstats/%s.py\n## Must not touch\n- everything else\n## Check\n- `./check full` passes.\n' "$1" "$2" "$3" "$2" "$2" "$2" "$2" > "$R/docs/tickets/$1-$2.md"; }
qticket 006 alpha none; qticket 007 beta none; qticket 008 gamma '#006'
git -C "$R" add -A; git -C "$R" commit -qm "queue tickets"; git -C "$R" push -q origin main
qbuild() { # NNN slug: start, one commit, review, pr, phase=pr
  cw start "$1" >/dev/null; local w=$R/.worktrees/ticket-$1
  mkdir -p "$w/src/textstats"; echo "def $2(): return 1" > "$w/src/textstats/$2.py"; git -C "$w" add -A; git -C "$w" commit -qm "$1: $2"
  cw review "$1" >/dev/null; printf 'Summary\n' > "$R/.git/coding-workflow/state/$1.pr.md"; cw pr "$1" >/dev/null; cw status set "$1" phase=pr >/dev/null
}
qbuild 006 alpha; qbuild 007 beta; qbuild 008 gamma
prst() { python3 -c "import json,sys;print(' '.join(p['state'] for p in json.load(open(sys.argv[1] + '/prs')) if p['headRefName'] == sys.argv[2]))" "$GHSTUB" "ticket/$1"; }
pjv() { git --git-dir="$REMOTE" show main:.claude-plugin/plugin.json | python3 -c 'import json,sys;print(json.load(sys.stdin)["version"])'; }
eq "queue: 006, 007 and 008 each have an open PR" "$(prst 006) $(prst 007) $(prst 008)" "OPEN OPEN OPEN"
git -C "$W4" fetch -q origin; git -C "$W4" merge -q -X theirs -m "004: main in" origin/main >/dev/null; git -C "$W4" push -q origin HEAD:refs/heads/ticket/004   # 004 is up to date, so only its gate can stop it
cw hold 005 >/dev/null
eq "hold 005: the PR carries the hold label" "$(python3 -c "import json,sys;print([l['name'] for p in json.load(open(sys.argv[1] + '/prs')) if p['headRefName'] == 'ticket/005' for l in p['labels']])" "$GHSTUB")" "['hold']"
cw status show | grep -qE '^ 005 .* HOLD ' && ok "hold 005: cw watch shows it as HOLD" || bad "hold 005: no HOLD row: $(cw status show)"
queue() { for _ in 1 2 3 4 5 6 7 8; do gh __queue; cw sync >/dev/null; done; }   # the workflow and GitHub's auto-merge, then cw sync (cw watch runs it when main moves)
rm -f "$GHSTUB/merged.log"; v0=$(pjv); queue
eq "queue: the three tickets merged" "$(prst 006) $(prst 007) $(prst 008)" "MERGED MERGED MERGED"
order=$(cut -d' ' -f1 "$GHSTUB/merged.log" | tr '\n' ' ')
case $order in "ticket/006 ticket/007 ticket/008 " | "ticket/007 ticket/006 ticket/008 ") ok "queue: the stacked ticket merges last" ;; *) bad "queue: merge order: $order (gates: $(cat "$GHSTUB/gates.log" 2>/dev/null | tail -n 5))" ;; esac
python3 - "$P/scripts" "$v0" "$GHSTUB/merged.log" <<'PY' && ok "queue: each merge raises the version on main" || bad "queue: versions: $v0 / $(cat "$GHSTUB/merged.log")"
import sys
sys.path.insert(0, sys.argv[1]); import cwlib as L
seen = [sys.argv[2]] + [l.split()[1] for l in open(sys.argv[3])]
assert all(L.ver_key(b) > L.ver_key(a) for a, b in zip(seen, seen[1:])), seen
PY
eq "queue: the merges are merge commits" "$(git --git-dir="$REMOTE" log --merges --format=%s main | grep -c '^Merge pull request #')" 3
eq "queue: a held PR is still open, and so is the PR whose review said spec: fail" "$(prst 005) $(prst 004)" "OPEN OPEN"
grep -q '^ticket/004: check-spec-compliance.sh failed: spec-compliance: the review failed' "$GHSTUB/gates.log" && ok "queue: the spec-compliance gate stopped the spec: fail PR" || bad "queue: 004 gates: $(cat "$GHSTUB/gates.log" 2>/dev/null)"
cw hold 005 --off >/dev/null; queue
eq "hold 005 --off: the PR rejoins the queue and merges" "$(prst 005) $(prst 004) $(prst 002)" "MERGED OPEN OPEN"
git -C "$R" fetch -q origin; git -C "$R" merge -q --ff-only origin/main   # section 8 commits on main again

# 8. the time limit: a claude that outlives E2E_TIMEOUT is killed with everything under it, and the report says so
ticket 003 sleepy none claude ""; git -C "$R" add -A; git -C "$R" commit -qm "003: ticket"; git -C "$R" push -q origin main
printf '#!/bin/sh\ntouch "%s/started"\nsh -c "sleep 300" "%s/child" &\nexec sh -c "sleep 300" "%s/main"\n' "$T" "$T" "$T" > "$T/bin/claude"   # runs past the limit, with a helper process
E2E_TIMEOUT=2; run_start 003 > "$T/start.out"; rc=$?
eq "timeout: run_start exits 124" "$rc" 124
[ -e "$T/started" ] && ok "timeout: the stub claude had started" || bad "timeout: stub claude never started (limit hit during setup)"
[ -z "$(pgrep -f -- "$T/")" ] && ok "timeout: no process left with the fixture path" || bad "timeout: stray processes: $(pgrep -fa -- "$T/")"
rep=$(timed_out_report)
echo "$rep" | grep -qxF "e2e real: FAIL timed out after 2s (fixture kept: $T)" && ok "timeout: report names the limit and the fixture" || bad "timeout report: $rep"
echo "$rep" | grep -q -- '--- claude stderr' && echo "$rep" | grep -q -- '--- cw start output' && ok "timeout: report has the start.out and stderr tails" || bad "timeout report tails: $rep"

[ $fails = 0 ] && echo "e2e stub: pass" || echo "e2e stub: FAIL"
exit $fails
