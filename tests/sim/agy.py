#!/usr/bin/env python3
"""Fake `agy` for tests/sim-run.sh. Zero model tokens.
- `--version`, `login --status`, `plugin list --json`: answer CLI/doctor checks.
- `-p <prompt>` (cw review): reads prompt from `-p`, ends with `spec: pass` or `spec: fail`.
- `-i "/build NNN ..."` (cw start): a build session in its worktree. Fires the real hook.py
  with Antigravity camelCase JSON payloads, walks /build phases, commits, runs cw review/pr/ci,
  fires Stop (idle/waiting fallback), and stays open at the prompt.
Log: $SIM_DIR/antigravity-NNN.log."""
import json, os, re, subprocess, sys, time
from pathlib import Path

P = Path(os.environ["SIM_PLUGIN"])
CW = [sys.executable, str(P / "scripts" / "cw")]
STEP = float(os.environ.get("SIM_STEP", 0.5))


def _flag_val(args, flag):
    for i, a in enumerate(args):
        if a == flag and i + 1 < len(args):
            return args[i + 1]
        if a.startswith(flag + "="):
            return a.split("=", 1)[1]
    return None


def main():
    args = sys.argv[1:]
    if args == ["--version"]:
        print("1.5.28")
        return 0
    if args == ["login", "--status"]:
        print("Signed in as sim@example.com (Google OAuth).")
        return 0
    if args[:3] == ["plugin", "list", "--json"]:
        print(json.dumps([{"name": "code", "enabled": True, "version": "0.2.38", "hooks": 6}]))
        return 0

    prompt = _flag_val(args, "-p") or _flag_val(args, "--print") or _flag_val(args, "--prompt")
    if prompt is not None:
        m = re.search(r"Review ticket (\d{3})", prompt)
        f = Path(os.environ["SIM_DIR"]) / "review-fail"
        plan = f.read_text().split() if f.exists() else []
        if m and m[1] in plan:
            plan.remove(m[1])
            f.write_text(" ".join(plan))
            print("Finding: the sim agy reviewer wants a change.\nspec: fail: sim: injected spec failure")
            return 0
        print("Reviewed by the sim agy reviewer: no findings.\nspec: pass")
        return 0

    iprompt = _flag_val(args, "-i") or _flag_val(args, "--prompt-interactive") or ""
    m = re.match(r"/build (\d{3})", iprompt)
    if not m:
        return 1
    n, wt = m[1], Path.cwd()
    sim = Path(os.environ["SIM_DIR"])
    log = open(sim / f"antigravity-{n}.log", "a", buffering=1)
    tr_path = sim / f"agy-tr-{n}.jsonl"
    if not tr_path.exists():
        tr_path.write_text(json.dumps({"step_index": 0, "type": "USER_INPUT", "content": iprompt}) + "\n")
    call_seq = [0]

    def say(x):
        print(x, flush=True)
        log.write(f"{time.strftime('%H:%M:%S')} {x}\n")

    def hook(ev, payload):
        r = subprocess.run(
            [sys.executable, str(P / "scripts" / "hook.py"), ev],
            input=json.dumps({"cwd": str(wt), "transcriptPath": str(tr_path), "conversationId": f"sim-{n}", **payload}),
            text=True, capture_output=True,
        )
        try:
            return json.loads(r.stdout) if r.stdout.strip() else {}
        except ValueError:
            return {}

    def cw(*a):
        call_seq[0] += 1
        cmd_str = f'python3 "{P}/scripts/cw" ' + " ".join(a)
        res = hook("pre-bash", {
            "hookEventName": "PreToolUse",
            "toolCall": {"id": f"tc-{call_seq[0]}", "name": "run_command", "args": {"CommandLine": cmd_str}},
        })
        if res.get("decision") == "deny":
            say(f"hook denied pre-bash: {res.get('reason')}")
        r = subprocess.run(CW + list(a), capture_output=True, text=True)
        say(f"$ cw {' '.join(a)} -> {r.returncode}: {(r.stdout + r.stderr).strip()[-300:]}")
        return r

    def phase(p):
        cw("status", "set", n, f"phase={p}")
        time.sleep(STEP * (8 if n in os.environ.get("SIM_SLOW", "").split() else 1))

    def git(*a):
        r = subprocess.run(["git", *a], capture_output=True, text=True)
        if r.returncode:
            say(f"git {' '.join(a)} failed: {r.stderr.strip()}")
        return r

    def review_and_pr():
        phase("review")
        for attempt in range(3):
            r = cw("review", n)
            if r.returncode:
                return False
            if "spec compliance: pass" in r.stderr:
                break
            if "blocked" in r.stderr:
                say("spec review failed twice: blocked-review, stopping")
                return False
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
            for b in check_blockers:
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
            if "review is stale" not in r.stderr:
                return False
            if not maybe_restack() or cw("review", n).returncode:
                return False
        else:
            return False
        phase("pr")
        return True

    say(f"agy session for {n} in {wt} (args {' '.join(args)})")
    hook("session-start", {"hookEventName": "SessionStart"})
    phase("start")
    cw("status", "base", n)
    phase("red")
    if n == os.environ.get("SIM_WAIT"):  # Antigravity waiting signal: turn ends before PR via Stop(fullyIdle=True)
        say("waiting at prompt before PR (Stop fullyIdle=True)")
        hook("stop", {"hookEventName": "Stop", "fullyIdle": True, "continuationActive": False})
        while not (sim / f"answer-{n}").exists():
            time.sleep(0.3)
        hook("prompt", {"hookEventName": "PreInvocation", "invocationNum": 0})
        say("prompt answered")
    Path("src").mkdir(exist_ok=True)
    Path(f"src/t{n}.py").write_text(f"VALUE_{n} = 1\n")
    if n in os.environ.get("SIM_SHARED", "").split():
        Path("src/shared.py").write_text(f"OWNER = '{n}'\n")
    phase("green")
    if n == os.environ.get("SIM_CRASH") and not (sim / f"crashed-{n}").exists():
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
        if n == os.environ.get("SIM_LIMIT"):
            sys.path.insert(0, str(P / "scripts"))
            import cwlib as L
            L.update(str(wt), n, timeout=1, limit_start=L.now() - 120)
            res = hook("limit", {
                "hookEventName": "PreToolUse",
                "toolCall": {"id": "tc-lim", "name": "run_command", "args": {"CommandLine": "ls"}},
            })
            say(f"limit hit: decision={res.get('decision')} phase={L.load(str(wt), n).get('phase')}")
            break
        r = cw("ci", n)
        verdict = (r.stdout.strip().splitlines() or [""])[-1]
        if verdict == "pass":
            break
        if verdict == "fail":
            log_ = cw("ci", n, "--log").stdout
            if n in os.environ.get("SIM_FLAKY", "").split() and not reran:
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
    time.sleep(float(os.environ.get("SIM_IDLE", 2)))
    hook("stop", {"hookEventName": "Stop", "fullyIdle": True, "continuationActive": False})
    while True:
        if not sys.stdin.readline():
            time.sleep(3600)


if __name__ == "__main__":
    sys.exit(main())
