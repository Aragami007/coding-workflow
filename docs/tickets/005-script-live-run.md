# 005: Script the live run as tests/e2e.sh
Blocked by: #016
Builder: claude
Effort: high
Issue: #11

## Data shape
`tests/e2e.sh stub|real`. Both stages build a fixture repo with a bare remote
and use the plugin from this checkout.
- stub: offline and CI-safe. Stub `claude`, `gh` and `node` on PATH record
  their arguments.
- real: real `claude` and network; run by hand before each release.

## Delivers
- Stage stub, in order, each asserted:
  1. `setup.py textstats` on a new repo, then `setup.py --refresh` is a no-op.
  2. A spec and two tickets (001 Claude-built, Effort high; 002 Codex-built,
     blocked by 001) pass the ticket lint.
  3. `cw start 001` creates `.worktrees/ticket-001` on `ticket/001` from the
     fresh base and launches `claude --model sonnet --effort high --advisor
     opus` with `/code:build 001`.
  4. `cw start 002` before 001 merges bases on `ticket/001` (stacked) and
     launches without `--advisor`.
  5. `cw review 001` calls the Codex companion with the derived base.
  6. `cw pr 001` checks gh auth, pushes without `-u`, and creates one PR;
     a rerun creates nothing.
  7. After a merge commit of ticket/001 into main, `cw clean` removes its
     worktree and `cw status base 002` is the merge-base with main.
- Stage real: `claude -p "/code:build 001"` in a fixture with one tiny ticket;
  asserts the state file reaches `phase=pr` with `check=pass` and the commit
  touches only May edit files. Prints `/usage`-style cost if available.
- CI runs `bash tests/e2e.sh stub` as a step of the `checks` job.

## May edit
- tests/e2e.sh
- .github/workflows/check.yml

## Must not touch
- scripts/, skills/, templates/, tests/smoke.sh

## Check
- `bash tests/e2e.sh stub` exits 0 on a clean tree and fails when any asserted
  step is broken (show one forced failure in the PR evidence).
- `bash tests/e2e.sh real` run once; its output pasted in the PR.
