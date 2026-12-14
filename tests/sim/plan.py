#!/usr/bin/env python3
"""A random but replayable plan for `tests/sim-run.sh fuzz`: `plan.py SEED` prints shell assignments.
Only faults the run must get through with no one there: a CI failure that the session fixes, a flaky CI run, a crashed
session, a failed cw start, slow builds, a GitHub API outage, a ticket added by a second cw run, squash merges, deleted
head branches, a plugin.json repo. (A conflict or a prompt needs you; scenarios conflict and afk cover those.)"""
import os, random, sys

seed = int(sys.argv[1])
provider = os.environ.get("SIM_PROVIDER", "claude")
r = random.Random(seed)
count = r.randint(10, 14)
nums = [f"{i:03d}" for i in range(1, count + 1)]
dag = []
for i, n in enumerate(nums):
    earlier = nums[:i]
    k = 0 if not earlier else r.choices([0, 1, 2], [50, 35, 15])[0]
    dag.append(f"{n}:{','.join('#' + b for b in r.sample(earlier, min(k, len(earlier)))) or 'none'}")
pick = lambda k: " ".join(sorted(r.sample(nums, k)))
fail, flaky, crash, failwt = r.sample(nums, 4)  # one fault per ticket: two before its PR are, by design, a "needs you"
plan = {
    "SIM_DAG": " ".join(dag),
    "FUZZ_MAX": r.randint(2, 4),
    "SIM_CI_DELAY": r.choice([1, 2, 3, 4]),
    "FUZZ_CI_FAIL": f"{fail} {flaky}",
    "SIM_FLAKY": flaky,
    "SIM_CRASH": crash,
    "SIM_FAIL_WT": failwt,
    "SIM_SLOW": pick(2),
    "FUZZ_SQUASH": r.choice(["", "1"]),
    "FUZZ_DELETE": r.choice(["", "1"]),
    "SIM_PJ": r.choice(["", "1"]),
    "FUZZ_OUTAGE": r.choice([0, 0, 10, 20]),
    "FUZZ_ADD": nums[-1],
    "SIM_CODEX": "" if provider == "antigravity" else pick(2),  # built and reviewed by Codex (Claude-only)
    "CW_CODEX_WAIT": 2,
    "SIM_CODEX_SECS": r.choice([1, 3, 5]),
}
for k, v in plan.items():
    print(f"export {k}='{v}'")
print(f"export FUZZ_ALL='{' '.join(nums)}' FUZZ_FIRST='{' '.join(nums[:-1])}'")
