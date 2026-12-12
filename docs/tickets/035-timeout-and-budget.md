# 035: Per-ticket time limit and token budget
Blocked by: #028
Builder: claude
Effort: high
Issue: #77
Spec: docs/specs/unattended-runs.md

## Data shape
A ticket gets two header lines under `Effort:`: `Timeout: <minutes>` and
`Budget: <tokens>` (`3M`, `800k` or a plain number). `cw start` records them
and the session's start time in the state. **Usage** (ticket 024) already
sums a ticket's tokens from its transcripts.

## Delivers
- `/code:tickets` writes `Timeout:` and `Budget:` for every ticket, sized to
  that ticket; the skill says how to size them.
- Ticket lint: both lines optional (old tickets keep working); when present,
  a timeout of 1 to 240 minutes and a budget of 100k to 20M tokens, else an
  error naming the file and value.
- Enforcement through the hooks, which run outside the sandbox: on each tool
  call (PreToolUse) and at Stop, when elapsed time or usage passes its limit,
  set `phase=blocked-timeout` or `phase=blocked-budget`, deny further tool
  calls except `cw status` and writing the summary, and tell the session to
  write a one-paragraph summary of where it stands to `<state_dir>/NNN.stop.md`
  and stop. The Stop hook lets a `blocked-*` session stop.
- No limits on the ticket: no enforcement (as today). Usage is checked at most
  once a minute, so the hook stays fast.
- `cw start NNN` on a `blocked-timeout`/`blocked-budget` ticket refuses unless
  the user passes `--extend <minutes|tokens>`, which raises the limit and
  resumes.
- GLOSSARY: Timeout, Budget, the two phases.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/hook.py
- hooks/hooks.json (added with the user's approval: the per-call check needs every tool)
- scripts/lint-tickets.py
- templates/ticket.md
- skills/tickets/SKILL.md
- skills/build/SKILL.md
- GLOSSARY.md
- docs/design.md
- tests/smoke.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- Any `deny` rule.
- Usage counting (ticket 024): read it, do not change it.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first: lint
  accepts `Timeout: 90` / `Budget: 3M`, rejects `Timeout: 300`,
  `Budget: 300M` and `Budget: abc`; a hook call past the timeout sets
  `blocked-timeout` and denies the next tool; past the budget sets
  `blocked-budget`; no limits means no denial; `cw start` refuses a blocked
  ticket without `--extend` and resumes with it.
