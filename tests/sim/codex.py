#!/usr/bin/env python3
"""Fake Codex companion for tests/sim-run.sh, run as `node <codex-companion.mjs> <command> ...` (the fake node drops the
script path). Jobs live in $SIM_DIR/codex.json. A build job (task --background --write) takes $SIM_CODEX_SECS seconds and
then writes src/t<NNN>.py in the worktree it was started from; Codex does not commit. adversarial-review ends with
`spec: pass` (or a fail for a ticket listed in $SIM_DIR/review-fail). Zero model tokens."""
import fcntl, json, os, re, sys, time
from pathlib import Path

SIM = Path(os.environ["SIM_DIR"])
DB = SIM / "codex.json"
SECS = float(os.environ.get("SIM_CODEX_SECS", 6))


def load():
    return json.loads(DB.read_text()) if DB.exists() else {}


def save(d):
    DB.write_text(json.dumps(d))


def settle(d, job):
    """A finished job writes its change once."""
    j = d[job]
    if j["status"] == "running" and time.time() - j["start"] >= SECS:
        wt = Path(j["cwd"])
        (wt / "src").mkdir(exist_ok=True)
        f = wt / "src" / f"t{j['ticket']}.py"
        f.write_text((f.read_text() if f.exists() else "") + f"VALUE_{j['ticket']} = 1  # codex job {job}\n")
        j["status"] = "completed"
    return j


def main():
    a = sys.argv[1:]
    cmd = a[0]
    with open(str(DB) + ".lock", "a") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        d = load()
        if cmd == "task":
            job = f"job-{len(d) + 1}"
            ticket = re.search(r"ticket-(\d{3})", os.getcwd())[1]
            d[job] = {"status": "running", "start": time.time(), "cwd": os.getcwd(), "ticket": ticket}
            save(d)
            print(json.dumps({"jobId": job}))
            return 0
        if cmd == "cancel":
            if a[1] in d:
                d[a[1]]["status"] = "cancelled"
                save(d)
            print("{}")
            return 0
        if cmd == "adversarial-review":
            m = re.search(r"ticket-(\d{3})", os.getcwd())
            f = SIM / "review-fail"
            plan = f.read_text().split() if f.exists() else []
            if m and m[1] in plan:
                plan.remove(m[1])
                f.write_text(" ".join(plan))
                print(json.dumps({"review": "Adversarial Review", "result": {"verdict": "needs-attention", "summary": "sim", "findings": [],
                                                                           "next_steps": ["spec: fail: sim: injected spec failure"]}}))
            else:
                print(json.dumps({"review": "Adversarial Review", "result": {"verdict": "approve", "summary": "sim: no findings", "findings": [],
                                                                           "next_steps": ["spec: pass"]}}))
            return 0
        job = a[1] if len(a) > 1 else ""
        if job not in d:
            print(f"No job found for {job}", file=sys.stderr)
            return 1
    if cmd == "status":  # outside the lock while it waits
        end = time.time() + (int(a[a.index("--timeout-ms") + 1]) / 1000 if "--wait" in a else 0)
        while True:
            with open(str(DB) + ".lock", "a") as lk:
                fcntl.flock(lk, fcntl.LOCK_EX)
                d = load()
                j = settle(d, job)
                save(d)
            if j["status"] != "running" or time.time() >= end:
                print(json.dumps({"job": {"id": job, "status": j["status"]}}))
                return 0
            time.sleep(0.3)
    if cmd == "result":
        j = load()[job]
        print(json.dumps({"storedJob": {"status": j["status"], "result": {"rawOutput": f"Codex: wrote src/t{j['ticket']}.py (sim job {job})\n"}}}))
        return 0
    print(f"sim codex: unknown command {cmd}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
