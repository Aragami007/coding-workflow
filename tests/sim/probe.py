#!/usr/bin/env python3
"""Probe for tests/sim-run.sh. `probe.py sample`: every 0.25 s, append the tmux windows and the ticket phases to
$SIM_DIR/samples.jsonl until $SIM_DIR/stop exists. `probe.py <check> [args]`: print one fact for the driver."""
import json, os, subprocess, sys, time
from pathlib import Path

SIM = Path(os.environ["SIM_DIR"])
REPO = Path(os.environ["SIM_REPO"])
STATE = REPO / ".git" / "coding-workflow" / "state"
PR_LATE = ("pr", "ci", "ci-pass", "blocked-ci", "merged")


def windows():
    r = subprocess.run(["tmux", "list-windows", "-a", "-F", "#{session_name}\t#{window_name}\t#{pane_dead}\t#{pane_pid}"],
                       capture_output=True, text=True)
    return [dict(zip(("session", "name", "dead", "pid"), x.split("\t"))) for x in r.stdout.splitlines()] if r.returncode == 0 else []


def phases():
    out = {}
    for f in STATE.glob("[0-9][0-9][0-9].json") if STATE.is_dir() else []:
        try:
            s = json.loads(f.read_text())
        except ValueError:
            continue
        out[f.stem] = s.get("blocked_from") if s.get("phase", "").startswith("blocked-") and s.get("blocked_from") else s.get("phase")
    return out


def gh():
    try:
        return json.loads((SIM / "gh.json").read_text())
    except (OSError, ValueError):
        return {"prs": [], "events": []}


def samples():
    return [json.loads(x) for x in (SIM / "samples.jsonl").read_text().splitlines() if x.strip()] if (SIM / "samples.jsonl").exists() else []


def running(sample):
    """Tickets counted as running at a sample: a window NNN or NNN! and a phase before pr (no failed start)."""
    names = {w["name"].rstrip("!") for w in sample["windows"] if w["name"].rstrip("!").isdigit()}
    fails = set(sample.get("runfail", []))
    return sorted(n for n in names if (sample["phases"].get(n) or "") not in PR_LATE and n not in fails)


def main():
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "sample":
        with open(SIM / "samples.jsonl", "a") as f:
            while not (SIM / "stop").exists():
                f.write(json.dumps({"t": round(time.time(), 2), "windows": windows(), "phases": phases(),
                                    "runfail": [p.stem.split(".")[0] for p in STATE.glob("*.runfail")] if STATE.is_dir() else []}) + "\n")
                f.flush()
                time.sleep(0.25)
    elif cmd == "merged":  # tickets whose PR merged, space-separated
        print(" ".join(sorted(p["head"][7:] for p in gh()["prs"] if p["state"] == "MERGED")))
    elif cmd == "open-prs":
        print(" ".join(f"#{p['number']}({p['head'][7:]}->{p['base']})" for p in gh()["prs"] if p["state"] == "OPEN"))
    elif cmd == "max-running":
        print(max((len(running(s)) for s in samples()), default=0))
    elif cmd == "starts-over":  # tickets cw run started while $1 or more were already running (the sample before)
        m, out, prev = int(args[0]), [], None
        for s in samples():
            if prev is not None:
                was = {w["name"].rstrip("!") for w in prev["windows"]}
                new = [w["name"].rstrip("!") for w in s["windows"] if w["name"].rstrip("!").isdigit() and w["name"].rstrip("!") not in was]
                # over the limit only if the others ran at the limit both before and after: a phase change lands between samples
                if new and len(running(prev)) >= m and len(set(running(s)) - set(new)) >= m:
                    out += new
            prev = s
        print(" ".join(out))
    elif cmd == "first":  # first time ticket $1 has a window, or reaches phase $2 (window|pr|merged)
        n, what = args
        for s in samples():
            if (what == "window" and any(w["name"].rstrip("!") == n for w in s["windows"])) or \
               (what != "window" and (s["phases"].get(n) or "") in (PR_LATE if what == "pr" else ("merged",))):
                print(s["t"]); return
        print("")
    elif cmd == "merged-at":  # time ticket $1's PR merged
        print(next((p.get("merged_at", "") for p in gh()["prs"] if p["head"] == f"ticket/{args[0]}" and p["state"] == "MERGED"), ""))
    elif cmd == "ci-failed":  # did a CI run fail for ticket $1's PR
        nums = {str(p["number"]) for p in gh()["prs"] if p["head"] == f"ticket/{args[0]}"}
        print("yes" if any(k.split(":")[0] in nums and r["fail"] for k, r in gh()["ci"].items()) else "no")
    elif cmd == "dead":  # windows whose program ended, or that wait at an ended loop, a failed start or an ended watch
        bad = []
        for w in windows():
            text = subprocess.run(["tmux", "capture-pane", "-p", "-t", f"{w['session']}:{w['name']}"], capture_output=True, text=True).stdout
            if w["dead"] == "1" or "Press Enter to close" in text or "close this window" in text:
                bad.append(f"{w['session']}:{w['name']}")
        print(" ".join(bad))
    elif cmd == "gh-rate":  # GitHub API calls per hour at the real intervals, from this run's calls per caller (sim clock scaled back)
        scale = {"run": 30 / float(os.environ.get("CW_RUN_POLL", 1)), "watch": 5 / float(os.environ.get("CW_WATCH_POLL", 0.5)),  # same per-pass calls
                 "ci": 20 / float(os.environ.get("CW_CI_POLL", 1))}
        rows = [x.split() for x in (SIM / "gh.log").read_text().splitlines() if x.strip()]
        dur = max(float(rows[-1][0]) - float(rows[0][0]), 1) if rows else 1
        calls = {}
        for x in rows:
            calls[x[1].strip("[]")] = calls.get(x[1].strip("[]"), 0) + 1
        print(round(sum(v / dur * 3600 / scale.get(k, 10) for k, v in calls.items())))  # event-driven calls: the sim is ~10x faster
    elif cmd == "phases":
        print(json.dumps(phases()))
    elif cmd == "windows":
        print(" ".join(f"{w['session']}:{w['name']}" for w in windows()))
    elif cmd == "live-sessions":  # tickets whose session process is alive
        print(" ".join(sorted(n for n, s in ((f.stem, json.loads(f.read_text())) for f in STATE.glob("[0-9][0-9][0-9].json"))
                              if s.get("pid") and Path(f"/proc/{s['pid']}").exists())))
    else:
        sys.exit(f"probe: unknown {cmd}")


if __name__ == "__main__":
    main()
