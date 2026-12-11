# 017: Release 0.2.0
Blocked by: #005, #015
Builder: claude
Effort: medium
Issue: #24

## Data shape
The release records evidence for each "Done when" item in
docs/specs/0.2.0.md; it changes no behaviour.

## Delivers
- .claude-plugin/plugin.json version `0.2.0`.
- docs/spikes.md: every question in the table has a final status with
  evidence from the 015, 016 and 005 runs: Codex as builder (where it edited,
  job state, reviewer agent), parallel builds, the stacked base, `cw review`
  and `cw pr` running with no manual step, and the `/usage` figures per ticket.
- docs/design.md: "Known gaps" reviewed; remove any the runs closed.
- README.md: the status line says 0.2.0 and links the spec.

## May edit
- .claude-plugin/plugin.json
- docs/spikes.md
- docs/design.md
- README.md

## Must not touch
- scripts/, skills/, templates/, tests/

## Check
- `./check full` passes and `bash tests/e2e.sh real` passes once; output in
  the PR.
- Every "Done when" item in docs/specs/0.2.0.md is backed by a link or quoted
  evidence in docs/spikes.md.
