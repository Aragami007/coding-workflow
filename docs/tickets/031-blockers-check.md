# 031: `blockers` CI check waits for every blocker to merge
Blocked by: none
Builder: codex
Effort: medium
Issue: #68
Spec: docs/specs/merge-queue.md

## Data shape
A ticket PR may merge only after every Blocker in its `Blocked by:` line has
its `ticket/MMM` PR merged into `main`. The check reads the ticket file at
the PR head and PR state from GitHub with `GITHUB_TOKEN`.

## Delivers
- `scripts/check-blockers.sh <head-ref>`, standalone, like
  `check-version.sh`:
  - Head ref not `ticket/NNN`: exit 0.
  - Reads `Blocked by:` from `docs/tickets/NNN-*.md` in the checkout. Every
    `#MMM` counts, not only the first.
  - `Blocked by: none`: exit 0.
  - For each blocker, `gh pr list --head ticket/MMM --base main --state merged
    --json number`; empty means unmerged.
  - Any unmerged blocker: exit 1 and print one line per open blocker
    (`blocker #MMM not merged into main`).
  - No ticket file for NNN: exit 0.
- `.github/workflows/ci.yml`: a job with id `blockers` that checks out the PR
  and runs the script with `github.head_ref`, with `GH_TOKEN` set to
  `secrets.GITHUB_TOKEN` and `permissions: pull-requests: read`. Do not
  change the workflow's `on:` block (ticket 030 owns it).
- Smoke runs the script with a stub `gh` on PATH.

## May edit
- scripts/check-blockers.sh
- .github/workflows/ci.yml
- tests/smoke.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- The `on:` block and the `version` job of `.github/workflows/ci.yml`.
- scripts/cw, scripts/cwlib.py, scripts/hook.py.

## Check
`bash tests/smoke.sh` has no FAIL lines (new cases, with a stub `gh`: open blocker fails, merged blocker passes, no blocker passes, two blockers with one open fails, non-ticket head passes) and `./check full` passes.
