# 027: `cw` accepts a short ticket number and pads it to three digits
Blocked by: none
Builder: claude
Effort: low
Issue: #50

## Data shape
A **ticket number** is three digits (`023`). `cw start 23` fails with
`docs/tickets/23-*.md does not exist on origin/main`, because `cw` uses the
text as typed in the ticket file glob, the branch `ticket/NNN`, the worktree
`ticket-NNN` and the state file name. Every `cw` subcommand that takes a
ticket number has the same gap: `start`, `pr`, `review`, `ci`, `watch` and
`status set`.

## Delivers
- One place in `scripts/cw` turns the typed number into three digits before
  any use: `23` and `023` both give `023`; `5` gives `005`.
- Applied to `start`, `pr NNN`, `review NNN`, `ci NNN`, `watch NNN` and
  `status set NNN`. `pr --docs BRANCH`, `issues`, `next` and `clean` are
  unchanged.
- A number that is not 1 to 3 digits (`0023`, `abc`, `-1`, empty) is
  refused with `cw: ticket number must be 1 to 3 digits, got '<text>'` and
  a non-zero exit. Nothing is created, no branch, no worktree, no state file.
- `cw watch` with no number and `cw status line` keep working.
- Be ambitious on the edge cases above: each one is a test line.

## May edit
- scripts/cw
- tests/smoke.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/cwlib.py
- scripts/hook.py
- templates/settings.json

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first:
  `cw start 23` and `cw start 023` make the same branch `ticket/023`;
  `cw ci 5` reads state `005`; `cw start 0023` and `cw start abc` exit
  non-zero and create nothing.
- `bash scripts/validate.sh` passes.
