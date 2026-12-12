# 028: `cw run` starts tickets wave by wave in tmux windows
Blocked by: #033
Builder: claude
Effort: medium
Issue: #63

## Data shape
Build this only after the merge-queue tickets have merged: once the queue
merges compliant PRs by itself, starting the next wave is the last manual
step. It also relies on `blockers_of` from `fix/multiple-blockers` (every ticket in
`Blocked by:` counts).

A **wave** is the set of named tickets that are ready to start at one
moment. A ticket is **ready** when `cw start` would accept it now
(`base_branch` gives a base, so at most one blocker is unmerged) and that
unmerged blocker, if any, has reached phase `pr` or later. The user already
runs several tickets at once in tmux; `cw run` does the bookkeeping:
which tickets are ready, opening their windows, and starting the next wave
as blockers move.

A ticket with a worktree but no window, a dead session and a phase before `pr`
(not `blocked-*`) is started again: `cw start` resumes it. A ticket at `pr` or
later, or `blocked-*`, gets no window. One `cw run` starts a ticket at most once.

## Delivers
`cw run NNN [NNN ...] [--max N] [--once] [--dry-run]`, run by the user
outside the sandbox:
- Uses the tmux session `cw-<repo folder name>`; creates it detached if
  missing. No `tmux` on PATH: exit non-zero with an install hint, change
  nothing.
- Each pass (every ~30 s, like `cw watch`): for each named ticket that has no
  window yet and is ready, open one interactive window named `NNN` running
  `cw start NNN` (`tmux new-window -d -t <session> -n NNN ...`). Never more
  than `--max` (default 3) named tickets running at once; running means a
  window exists and the phase is before `pr`.
- A ticket whose phase becomes `blocked-*`, or that `cw status` shows as
  stalled, gets its window renamed `NNN!` and one line printed
  (`cw run: 029 blocked-review; tmux attach -t <session>`), once per change.
- Stops when every named ticket is merged (exit 0), or when nothing is
  running and nothing named can become ready (exit 1). Prints one summary
  line per ticket: phase and PR link.
- `--dry-run` prints the waves it would start, in order, from the
  `Blocked by:` lines and current phases, and starts nothing. `--once` runs a
  single pass and exits (for tests).
- Rerun-safe: a ticket that already has a window or a worktree is not
  started twice; `cw start` resumes it as today.
- Never merges, never answers prompts, never sends keys into a window.
- Edge cases, one test each: unknown ticket number (refused, nothing
  started); a cycle in `Blocked by:` (refused, names the tickets); two
  unmerged blockers (waits, does not start); `--max 1` with two ready
  tickets (starts one); a named ticket blocked by an unnamed one that is not
  merged (waits, and the summary says which blocker).

## May edit
- scripts/cw
- scripts/cwlib.py
- tests/smoke.sh
- README.md
- docs/design.md
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/hook.py
- templates/settings.json
- skills/
- `cw start`'s behaviour: `cw run` only calls it.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, with a
  stub `tmux` on PATH that logs its arguments: ready tickets get one
  `new-window` each and blocked ones none; `--max` caps the count; a
  blocked-review ticket's window is renamed `NNN!`; `--dry-run` prints the
  waves and calls no `tmux`; each edge case above.
- `bash scripts/validate.sh` and `./check full` pass.
