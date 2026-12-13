---
name: tickets
description: Split a spec into ticket files in docs/tickets. Run in a fresh context after /code:to-spec.
disable-model-invocation: true
argument-hint: "<spec path>"
---
Split the spec (`$ARGUMENTS`, or the newest file in `docs/specs/`) into vertical-slice tickets. Do not interview. Read `GLOSSARY.md` and the ADRs first.

Work on branch `tickets/<feature>` (`git switch -c tickets/<feature>`). Never push to main.

Write `docs/tickets/NNN-<slug>.md` (NNN continues the highest existing number, three digits) from `${CLAUDE_PLUGIN_ROOT}/templates/ticket.md`:

```markdown
# NNN: <title>
Blocked by: #MMM | none
Builder: claude | codex
Effort: low | medium | high | xhigh
Timeout: <minutes>
Budget: <tokens>
Spec: docs/specs/<feature>.md
## Data shape
## Delivers
## May edit
## Must not touch
## Check
```

Rules:
- `Data shape` and `Delivers` use `GLOSSARY.md` terms only. Do not invent names.
- `Delivers` and `Check` list the edge cases one by one. Add "be ambitious" where completeness matters: the builder's defaults lean to the minimum.
- `May edit` is one folder or a few exact paths, one per bullet. `Must not touch` lists neighbours at risk.
- `Check` is a command or one-line assertion.
- `Builder: claude` always, unless the user asked for Codex on that ticket. Codex is optional and used only when the user chooses it.
- `Effort: high` when the ticket shapes an interface or touches more than one module; otherwise `medium`. `cw start` launches Sonnet at this effort, with an Opus advisor on Claude-built tickets.
- `Timeout:` (minutes, 1 to 240) and `Budget:` (tokens, 100k to 20M: `800k`, `3M` or a plain number) go in every ticket, sized to that ticket. The session stops at whichever it reaches first. Start from `60` and `6M` for `Effort: low`, `90` and `10M` for `medium`, `180` and `20M` for `high` and `xhigh`. Raise them for many Check cases or a slow test suite; a ticket that needs more than the maximum is too big, so split it. Time runs from `cw start` and includes waits for review and CI. Tokens include cache reads, so a budget below 2M stops almost any build.
- `Spec:` names the spec file the ticket was cut from (one existing file under `docs/specs/`). The lint requires it on a new ticket, and the review checks the diff against that spec. The issue step below writes `Issue:` after `Effort:`; leave `Spec:` where the template puts it.
- Each ticket is one reviewable PR. Order by dependency; set `Blocked by` honestly.

Finish:
1. `python3 ${CLAUDE_PLUGIN_ROOT}/scripts/lint-tickets.py docs/tickets`; fix what it reports.
2. `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" issues`. It opens one GitHub issue per ticket and writes `Issue: #<n>` under `Effort:`. Do not write that line yourself. Run it as its own Bash call, exactly as written.
3. Commit the spec and tickets.
4. `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" pr --docs tickets/<feature>`. Run it as its own Bash call, exactly as written.

Next: merge the spec and tickets PR, then `cw next`.
