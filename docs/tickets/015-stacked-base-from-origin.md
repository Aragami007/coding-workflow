# 015: A stacked ticket's blocker is read from origin/main when the file is missing locally
Blocked by: none
Builder: codex
Effort: medium
Issue: #22

## Data shape
`fresh_base(root, n)` decides the base from the ticket's `Blocked by:` line.
Today it reads the ticket from the main checkout's working tree only, so a
ticket that exists only on origin/main (not yet pulled) looks unblocked and is
based on `main` instead of its blocker's branch.

## Delivers
- In scripts/cwlib.py `fresh_base`: after `git fetch`, when
  `docs/tickets/<n>-*.md` is missing from the working tree, read its text from
  `origin/main` (`git ls-tree` plus `git show`) before calling `base_branch`.
- No other behaviour change: a ticket present locally is read as today.
- Version bump in .claude-plugin/plugin.json.

## May edit
- scripts/cwlib.py
- tests/smoke.sh
- .claude-plugin/plugin.json

## Must not touch
- scripts/cw, scripts/hook.py, skills/, templates/

## Check
- New smoke case, failing first: a fixture where ticket 002 (`Blocked by: #001`)
  exists only on origin/main and `ticket/001` is unmerged; `fresh_base` returns
  the `ticket/001` branch, not `main`.
- The existing fresh-base cases still pass; `./check full` passes.
