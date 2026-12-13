#!/usr/bin/env python3
"""Fake GitHub for tests/sim-run.sh: the `gh` CLI (as `gh ...`) and the server (`ghsim.py daemon`).

State is one JSON file, $SIM_GH (locked with flock). The remote is the bare repo $SIM_ORIGIN.
- PRs: number, head, base, title, body, state OPEN|MERGED|CLOSED, labels, armed (auto-merge), merged_at.
- CI: one run per (PR, head commit), started when the server first sees the commit, finished after $SIM_CI_DELAY s.
  $SIM_DIR/ci-fail lists ticket numbers whose next CI run fails (one line, one failure).
- Auto-merge: armed when a PR into main opens or its head moves (the automerge workflow's opened/synchronize), never on a
  base edit; the `hold` label disarms. The server merges an armed PR into main (merge commit) once CI passed on the head
  and main is an ancestor of the head ("require branches to be up to date").
Every call is logged to $SIM_DIR/gh.log; a call this fake does not know goes to $SIM_DIR/gh.unknown and exits 1.
Standard library only."""
import contextlib, fcntl, json, os, subprocess, sys, time
from pathlib import Path

SIM = Path(os.environ["SIM_DIR"])
STATE = Path(os.environ.get("SIM_GH", SIM / "gh.json"))
ORIGIN = os.environ["SIM_ORIGIN"]
DELAY = float(os.environ.get("SIM_CI_DELAY", 3))  # read by the daemon and every gh call alike (setup exports it)
URL = "https://github.com/sim/cw-pilot"


@contextlib.contextmanager
def locked():
    with open(str(STATE) + ".lock", "a") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        s = json.loads(STATE.read_text()) if STATE.exists() else {"next": 1, "prs": [], "ci": {}, "events": []}
        yield s
        tmp = STATE.with_suffix(".tmp")
        tmp.write_text(json.dumps(s, indent=1))
        tmp.replace(STATE)


def git(*a):
    r = subprocess.run(["git", "--git-dir", ORIGIN, *a], capture_output=True, text=True)
    return r.returncode, r.stdout.strip()


def tip(branch):
    rc, out = git("rev-parse", "--verify", "-q", f"refs/heads/{branch}")
    return out if rc == 0 else None


def ancestor(a, b):
    return git("merge-base", "--is-ancestor", a, b)[0] == 0


def ticket(pr):
    return pr["head"].removeprefix("ticket/")


def event(s, what):
    s["events"].append([round(time.time(), 2), what])


def ci_run(s, pr, sha):
    """The CI run of this PR's head commit, started now when new (the push event)."""
    key = f"{pr['number']}:{sha}"
    run = s["ci"].get(key)
    if not run:
        fail_file = SIM / "ci-fail"
        plan = fail_file.read_text().split() if fail_file.exists() else []
        injected = ticket(pr) in plan
        fail = injected or not spec_pass(pr)  # the spec-compliance job fails a PR without a pass line
        if injected:
            plan.remove(ticket(pr))
            fail_file.write_text(" ".join(plan))
        run = s["ci"][key] = {"start": time.time(), "fail": fail, "id": 1000 + len(s["ci"]), "injected": injected}
        event(s, f"ci start #{pr['number']} {sha[:7]}{' (will fail)' if fail else ''}")
    return run


def spec_pass(pr):
    return "Spec compliance: pass" in (pr.get("body") or "")


def ci_bucket(run):
    if time.time() - run["start"] < DELAY:
        return "pending"
    return "fail" if run["fail"] else "pass"


def tick(s):
    """One server step: start CI for new heads, arm on synchronize, merge what auto-merge would merge."""
    for pr in s["prs"]:
        if pr["state"] != "OPEN":
            continue
        sha = tip(pr["head"])
        if not sha:
            continue
        if sha != pr["head_oid"]:  # synchronize
            pr["head_oid"] = sha
            pr["armed"] = pr["base"] == "main" and "hold" not in pr["labels"]
            event(s, f"push #{pr['number']} {sha[:7]} armed={pr['armed']}")
        run = ci_run(s, pr, sha)
        main = tip("main")
        if pr["armed"] and pr["base"] == "main" and "hold" not in pr["labels"] and ci_bucket(run) == "pass" and ancestor(main, sha):
            rc, tree = git("rev-parse", f"{sha}^{{tree}}")
            squash = (SIM / "squash").exists()  # server settings are files: every gh caller, in or out of tmux, sees them
            parents = ["-p", main] + ([] if squash else ["-p", sha])
            rc2, new = git("commit-tree", tree, *parents, "-m", f"{'Squash' if squash else 'Merge'} pull request #{pr['number']} from {pr['head']}")
            if rc or rc2 or git("update-ref", "refs/heads/main", new, main)[0]:
                continue
            pr.update(state="MERGED", merged_at=time.time())
            event(s, f"merged #{pr['number']} ({pr['head']}) as {new[:7]}{' (squash)' if squash else ''}")
            if (SIM / "delete-branches").exists():  # "automatically delete head branches": GitHub retargets the PRs based on it
                git("update-ref", "-d", f"refs/heads/{pr['head']}")
                for o in s["prs"]:
                    if o["state"] == "OPEN" and o["base"] == pr["head"]:
                        o["base"], o["armed"] = "main", "hold" not in o["labels"]  # the edited event arms it
                        event(s, f"retarget #{o['number']} -> main (branch {pr['head']} deleted) armed={o['armed']}")


def merge_state(s, pr):
    if pr["state"] != "OPEN":
        return "UNKNOWN"
    sha, base = tip(pr["head"]), tip(pr["base"])
    if not sha or not base:
        return "UNKNOWN"
    if not ancestor(base, sha):
        return "DIRTY" if git("merge-tree", "--write-tree", base, sha)[0] == 1 else "BEHIND"
    return "CLEAN" if ci_bucket(ci_run(s, pr, sha)) == "pass" else "BLOCKED"


def view(s, pr):
    sha = tip(pr["head"]) or pr["head_oid"]
    return {"number": pr["number"], "state": pr["state"], "reviewDecision": "", "labels": [{"name": x} for x in pr["labels"]],
            "url": f"{URL}/pull/{pr['number']}", "headRefOid": sha, "headRefName": pr["head"], "baseRefName": pr["base"],
            "title": pr["title"], "body": pr["body"], "mergeable": "CONFLICTING" if merge_state(s, pr) == "DIRTY" else "MERGEABLE",
            "mergeStateStatus": merge_state(s, pr),
            "autoMergeRequest": {"mergeMethod": "MERGE"} if pr["armed"] else None}


def opt(args, name, default=None):
    return args[args.index(name) + 1] if name in args else default


def out(data, args):
    fields = opt(args, "--json")
    pick = lambda d: {k: d.get(k) for k in fields.split(",")} if fields else d
    data = [pick(x) for x in data] if isinstance(data, list) else pick(data)
    jq = opt(args, "--jq")
    if jq:
        print(data.get(jq.lstrip(".")) if isinstance(data, dict) else json.dumps(data))
    else:
        print(json.dumps(data))


def find(s, num):
    return next((p for p in s["prs"] if str(p["number"]) == str(num)), None)


def gh(args):
    a = args
    if (SIM / "gh-down").exists():  # an outage of the GitHub API: every call fails, as gh does on a 5xx
        print("HTTP 502: Bad Gateway (https://api.github.com/graphql)", file=sys.stderr)
        return 1
    with locked() as s:
        tick(s)
        if a[:2] == ["auth", "status"]:
            return 0
        if a[:2] == ["pr", "list"]:
            st = opt(a, "--state", "open").upper()
            prs = [p for p in reversed(s["prs"]) if (not opt(a, "--head") or p["head"] == opt(a, "--head"))
                   and (st == "ALL" or p["state"] == st)]
            out([view(s, p) for p in prs[: int(opt(a, "--limit", 30))]], a)
            return 0
        if a[:2] == ["pr", "create"]:
            head, base = opt(a, "--head"), opt(a, "--base")
            if not tip(head):
                print(f"pull request create failed: head {head} not pushed", file=sys.stderr)
                return 1
            if any(p["head"] == head and p["state"] == "OPEN" for p in s["prs"]):
                print(f"a pull request for branch \"{head}\" already exists", file=sys.stderr)
                return 1
            body = Path(opt(a, "--body-file")).read_text() if opt(a, "--body-file") else ""
            pr = {"number": s["next"], "head": head, "base": base, "title": opt(a, "--title", ""), "body": body, "state": "OPEN",
                  "labels": [], "armed": base == "main", "head_oid": tip(head)}
            s["next"] += 1
            s["prs"].append(pr)
            event(s, f"opened #{pr['number']} {head} -> {base} armed={pr['armed']}")
            ci_run(s, pr, pr["head_oid"])
            print(f"{URL}/pull/{pr['number']}")
            return 0
        if a[:2] == ["pr", "edit"]:
            pr = find(s, a[2])
            if not pr:
                return 1
            if "--body-file" in a:
                pr["body"] = Path(opt(a, "--body-file")).read_text()
                run = s["ci"].get(f"{pr['number']}:{tip(pr['head'])}")  # the edited event reruns the spec-compliance job
                if run and run["fail"] != (not spec_pass(pr)) and not run.get("injected"):
                    run.update(start=time.time(), fail=not spec_pass(pr))
            if "--base" in a:
                pr["base"] = opt(a, "--base")
                event(s, f"retarget #{pr['number']} -> {pr['base']}")
            if "--add-label" in a:
                pr["labels"] = sorted(set(pr["labels"]) | {opt(a, "--add-label")})
                pr["armed"] = pr["armed"] and opt(a, "--add-label") != "hold"
            if "--remove-label" in a:
                pr["labels"] = [x for x in pr["labels"] if x != opt(a, "--remove-label")]
                pr["armed"] = pr["armed"] or (pr["base"] == "main" and opt(a, "--remove-label") == "hold")
            print(f"{URL}/pull/{pr['number']}")
            return 0
        if a[:2] == ["pr", "view"]:
            pr = find(s, a[2])
            if not pr:
                return 1
            out(view(s, pr), a)
            return 0
        if a[:2] == ["pr", "checks"]:
            pr = find(s, a[2])
            if not pr:
                return 1
            run = ci_run(s, pr, tip(pr["head"]))
            out([{"name": "check", "bucket": ci_bucket(run), "link": f"{URL}/actions/runs/{run['id']}/job/1", "state": ci_bucket(run)}], a)
            return 0
        if a[:2] == ["run", "view"]:
            print("check\tRun ./check\t##[error] sim: injected CI failure\ncheck\tRun ./check\tProcess completed with exit code 1.")
            return 0
        if a[:2] == ["run", "rerun"]:
            run = next((r for r in s["ci"].values() if str(r["id"]) == a[2]), None)
            if run:
                run.update(start=time.time(), fail=False)
            return 0
        if a[:1] == ["issue"] or a[:1] == ["label"]:
            print("[]" if "list" in a[:2] else "")
            return 0
        if a[:1] == ["api"]:
            print("{}")
            return 0
    with open(SIM / "gh.unknown", "a") as f:
        f.write(" ".join(a) + "\n")
    print(f"sim gh: unknown call: {' '.join(a)}", file=sys.stderr)
    return 1


def daemon():
    while not (SIM / "stop").exists():
        with locked() as s:
            tick(s)
        time.sleep(0.3)


if __name__ == "__main__":
    if sys.argv[1:] == ["daemon"]:
        daemon()
    else:
        try:  # the cw command that called gh (run, watch, ci, ...), for the rate check
            parent = open(f"/proc/{os.getppid()}/cmdline").read().split("\0")
            caller = next((parent[i + 1] for i, x in enumerate(parent) if x.endswith("scripts/cw") and i + 1 < len(parent)), "other")
        except OSError:
            caller = "other"
        with open(SIM / "gh.log", "a") as f:
            f.write(f"{time.time():.2f} [{caller}] {os.getcwd()} gh {' '.join(sys.argv[1:])}\n")
        sys.exit(gh(sys.argv[1:]))
