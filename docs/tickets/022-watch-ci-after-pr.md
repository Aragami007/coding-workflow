# 022: Watch CI after the PR opens and fix failures in the ticket session
Blocked by: none
Builder: claude
Effort: high
Issue: #41

## Data shape
A ticket session has a phase. This ticket adds two: `ci` (PR open, checks
not yet settled) and `ci-pass`, plus the stop phase `blocked-ci`. `cw status`
shows `blocked-ci` prominently, like `blocked-review`. The PR has checks. A
check run has a result: pass, fail or pending. A failed check run has a log.

## Delivers
Build skill step 8, on by default, after `cw pr`. Sets `phase=ci`.

`cw ci NNN`:
- Waits for the PR's checks: at most 9 minutes per call, at most 30 minutes
  in total across calls for that ticket.
- Prints exactly one word: `pass`, `fail` or `pending`. `pending` means the
  per-call or total limit ran out with checks still running.
- `cw ci NNN --log` prints only the failed job's error lines, trimmed.
  Passing jobs and setup noise are left out.
- Uses reads only (`gh pr checks`, `gh run view --log-failed`). No new
  sandbox exclusions. Pushes stay in `cw pr`.

Step 8 flow:
- `pass` → `phase=ci-pass`, done.
- `fail` → if `./check full` passes locally, rerun the failed job once
  (`gh run rerun --failed`) and wait again. Otherwise reproduce, fix within
  May edit, commit, run `cw pr NNN` (it pushes, no second PR), wait again.
- Re-review: run `cw review` again only if the fix touches non-test files.
  Otherwise add "CI fix: <one line>" to the PR body.
- Stop at once with `phase=blocked-ci` and a summary for the user (failing
  check, error lines, what was tried, PR link, suggested next step) after:
  - 2 failed fix attempts;
  - a failure that needs edits outside May edit;
  - main having moved under the PR.
- Reopening the ticket (`cw start NNN`) with `phase=ci` resumes at step 8.

Be ambitious on edge cases: no PR yet, no checks configured (report `pass`
only if the PR has no checks at all, and say so), `--log` on a passing PR
(prints nothing, exits 0), a second `cw ci` call after the 30 minute total.

## May edit
- scripts/cw
- scripts/cwlib.py
- skills/build/SKILL.md
- tests/smoke.sh
- tests/e2e.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- templates/settings.json (no new sandbox exclusions)
- scripts/hook.py
- skills/tickets/, skills/to-spec/

## Check
- `bash tests/smoke.sh` has no FAIL lines. The gh stub gains `pr checks` and
  `run view --log-failed`. Cases: pass; fail → fix → pass; flaky → rerun →
  pass; 2 failures → `blocked-ci`; `cw status` shows `blocked-ci`;
  `cw start NNN` at `phase=ci` resumes at step 8.
- `bash tests/e2e.sh stub` covers the same four paths through the build skill.
- `bash scripts/validate.sh` passes.
- `./check full` passes.
