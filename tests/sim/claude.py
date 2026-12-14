#!/usr/bin/env python3
"""Fake `claude` for tests/sim-run.sh. Zero model tokens.
- `claude -p ...` (cw review's reviewer): reads the prompt, ends with `spec: pass`.
- `claude ... "/code:build NNN"` (cw start): a build session in its worktree. It runs the session-start hook (pid, tmux),
  walks the /build phases with cw status set, writes and commits a change, runs the real cw review, cw pr and cw ci
  (a CI fail gets cw ci --log, a fix commit, review, pr and ci again), and then stays open at the prompt like a real
  session. Every cw call is preceded by the pre-bash hook, which sends pending notifications as in a real session.
- anything else (`claude plugin list`, `--version`): exits 1.
Log: $SIM_DIR/claude-NNN.log."""
import json, os, re, subprocess, sys, time
from pathlib import Path

P = Path(os.environ["SIM_PLUGIN"])
CW = [sys.executable, str(P / "scripts" / "cw")]
STEP = float(os.environ.get("SIM_STEP", 0.5))


def main():
    args = sys.argv[1:]
    if "-p" in args:
        prompt = sys.stdin.read()
        m = re.search(r"Review ticket (\d{3})", prompt)
        f = Path(os.environ["SIM_DIR"]) / "review-fail"  # tickets whose next review fails, one per line entry
        plan = f.read_text().split() if f.exists() else []
        if m and m[1] in plan:
            plan.remove(m[1])
            f.write_text(" ".join(plan))
            print("Finding: the sim reviewer wants a change.\nspec: fail: sim: injected spec failure")
            return 0
        print("Reviewed by the sim reviewer: no findings.\nspec: pass")
        return 0
    m = re.match(r"/code:build (\d{3})", args[-1] if args else "")
    if not m:
        return 1
    n, wt = m[1], Path.cwd()
    log = open(Path(os.environ["SIM_DIR"]) / f"claude-{n}.log", "a", buffering=1)

    def say(x):
        print(x, flush=True)
        log.write(f"{time.strftime('%H:%M:%S')} {x}\n")

    def hook(ev, extra=None):
        subprocess.run([sys.executable, str(P / "scripts" / "hook.py"), ev], input=json.dumps({"cwd": str(wt), **(extra or {})}),
                       text=True, capture_output=True)

    def cw(*a):
        hook("pre-bash", {"tool_input": {"command": "python3 cw " + " ".join(a)}})
        r = subprocess.run(CW + list(a), capture_output=True, text=True)
        say(f"$ cw {' '.join(a)} -> {r.returncode}: {(r.stdout + r.stderr).strip()[-300:]}")
        return r

    def phase(p):
        cw("status", "set", n, f"phase={p}")
        time.sleep(STEP * (8 if n in os.environ.get("SIM_SLOW", "").split() else 1))  # a slow build: its blockers merge first

    def git(*a):
        r = subprocess.run(["git", *a], capture_output=True, text=True)
        if r.returncode:
            say(f"git {' '.join(a)} failed: {r.stderr.strip()}")
        return r

    def codex_built():
        return bool(re.search(r"^Builder:\s*codex", next(Path("docs/tickets").glob(f"{n}-*.md")).read_text(), re.M))

    def review_and_pr():
        phase("review")
        for attempt in range(3):  # skill step 6: a spec fail is fixed, committed and reviewed again; blocked-review stops
            r = cw("review", n)
            if r.returncode:
                return False
            if "spec compliance: pass" in r.stderr:
                break
            if "blocked" in r.stderr:
                say("spec review failed twice: blocked-review, stopping")
                return False
            if codex_built():  # skill step 3: a review fix goes back to Codex the same way
                while (rc := cw("codex", n).returncode) == 3:
                    pass
                if rc:
                    return False
            else:
                Path(f"src/t{n}.py").write_text(Path(f"src/t{n}.py").read_text() + f"# review fix {attempt + 1}\n")
            git("commit", "-qam", f"{n}: review fix {attempt + 1}")
        else:
            return False
        body = Path(subprocess.run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], capture_output=True,
                                   text=True).stdout.strip()) / "coding-workflow" / "state" / f"{n}.pr.md"
        if not body.exists():
            body.write_text(f"## Summary\nSim build of ticket {n}.\n## Evidence\nBefore: fail. After: pass.\n## Merge Danger\nNone.\n")
        def maybe_restack():
            text = next(Path("docs/tickets").glob(f"{n}-*.md")).read_text()
            bl = re.search(r"^Blocked by:(.*)$", text, re.M)
            op = subprocess.run(["gh", "pr", "list", "--head", f"ticket/{n}", "--state", "open", "--json", "baseRefName", "--limit", "1"],
                                capture_output=True, text=True).stdout.strip()
            try:
                prs = json.loads(op) if op else []
            except ValueError:
                prs = []
            base_ref = prs[0].get("baseRefName", "") if prs else ""
            check_blockers = ([base_ref.removeprefix("ticket/")] if base_ref.startswith("ticket/")
                              else [b.zfill(3) for b in re.findall(r"#?(\d+)", bl[1] if bl else "")])
            for b in check_blockers:  # skill step 7: a blocker that merged means cw restack first
                merged = subprocess.run(["gh", "pr", "list", "--head", f"ticket/{b}", "--state", "merged", "--json", "number"],
                                        capture_output=True, text=True).stdout.strip()
                if merged not in ("", "[]"):
                    r = cw("restack", n)
                    if r.returncode and "needs none" not in r.stderr + r.stdout and "nothing to restack" not in r.stderr + r.stdout:
                        say("restack failed; stopping as the skill says")
                        return False
                    break
            return True

        if not maybe_restack():
            return False
        for _ in range(3):
            r = cw("pr", n)
            if not r.returncode:
                break
            if "review is stale" not in r.stderr:  # what the message says: review (and restack if blocker merged), then pr
                return False
            if not maybe_restack() or cw("review", n).returncode:
                return False
        else:
            return False
        phase("pr")
        return True

    say(f"session for {n} in {wt} (args {' '.join(args)})")
    hook("session-start")
    phase("start")
    cw("status", "base", n)
    phase("red")
    sim = Path(os.environ["SIM_DIR"])
    if n == os.environ.get("SIM_WAIT"):  # stops at a permission prompt until the harness answers it
        say("waiting at a permission prompt")
        hook("notification", {"hook_event_name": "Notification", "message": "Claude needs your permission to use Bash", "notification_type": "permission_prompt"})
        while not (sim / f"answer-{n}").exists():
            time.sleep(0.3)
        hook("after", {"tool_input": {"command": "ls"}})
        say("prompt answered")
    Path("src").mkdir(exist_ok=True)
    codex = re.search(r"^Builder:\s*codex", next(Path("docs/tickets").glob(f"{n}-*.md")).read_text(), re.M)
    if codex:  # skill step 3, codex: cw codex until it stops saying 3 (still working); Codex writes, the session commits
        while (r := cw("codex", n)).returncode == 3:
            pass
        if r.returncode:
            say("cw codex failed; stopping as the skill says")
            codex = None
            while True:
                time.sleep(3600)
    else:
        Path(f"src/t{n}.py").write_text(f"VALUE_{n} = 1\n")
    if n in os.environ.get("SIM_SHARED", "").split():  # these tickets all edit one file: their PRs conflict
        Path("src/shared.py").write_text(f"OWNER = '{n}'\n")
    phase("green")
    if n == os.environ.get("SIM_CRASH") and not (sim / f"crashed-{n}").exists():  # the session dies mid-build, once
        (sim / f"crashed-{n}").touch()
        say("crashing")
        os._exit(9)
    git("add", "src")
    git("commit", "-q", "-m", f"{n}: sim change")
    phase("checks")
    ok = review_and_pr()
    fixes, reran = 0, False
    while ok:
        cw("status", "set", n, "phase=ci")
        if n == os.environ.get("SIM_LIMIT"):  # the time limit runs out while CI runs: the limit hook blocks the session
            sys.path.insert(0, str(P / "scripts"))
            import cwlib as L
            L.update(str(wt), n, timeout=1, limit_start=L.now() - 120)
            hook("limit", {"tool_input": {"command": "ls"}})
            say(f"limit hit: phase {L.load(str(wt), n).get('phase')}")
            break
        r = cw("ci", n)
        verdict = (r.stdout.strip().splitlines() or [""])[-1]
        if verdict == "pass":
            break
        if verdict == "fail":
            log_ = cw("ci", n, "--log").stdout
            if n in os.environ.get("SIM_FLAKY", "").split() and not reran:  # skill step 8.1: ./check passes, so rerun once
                run_id = re.search(r"== run (\d+)", log_)
                cw("status", "set", n, "ci_rerun=wait")
                subprocess.run(["gh", "run", "rerun", run_id[1] if run_id else "0", "--failed"], capture_output=True)
                say("flaky: reran the failed job")
                reran = True
                continue
            if fixes >= 2:
                cw("status", "set", n, "phase=blocked-ci")
                break
            fixes += 1
            phase("fixing")
            Path(f"src/t{n}.py").write_text(f"VALUE_{n} = {1 + fixes}  # CI fix {fixes}\n")
            git("commit", "-qam", f"{n}: CI fix {fixes}")
            ok = review_and_pr()
            continue
        if verdict != "pending":
            say(f"cw ci gave '{verdict}'; stopping")
            break
    say("build finished; waiting at the prompt")
    time.sleep(float(os.environ.get("SIM_IDLE", 2)))  # Claude Code sends idle_prompt about 60 s after its last response
    hook("notification", {"hook_event_name": "Notification", "message": "Claude is waiting for your input", "notification_type": "idle_prompt"})
    hook("stop") if os.environ.get("SIM_STOP_HOOK") else None
    while True:  # a session left open: the process stays, like claude at its prompt
        if not sys.stdin.readline():
            time.sleep(3600)


if __name__ == "__main__":
    sys.exit(main())
