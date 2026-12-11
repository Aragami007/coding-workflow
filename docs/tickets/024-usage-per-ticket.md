# 024: Record each ticket's token usage in `cw status`
Blocked by: none
Builder: claude
Effort: medium
Issue: #46

## Data shape
The state file lists the ticket's `transcripts` (JSONL files under
`~/.claude/projects/`). Each assistant line holds a `usage` object:
`input_tokens`, `output_tokens`, `cache_creation_input_tokens`,
`cache_read_input_tokens`. A streamed message can repeat on several lines,
so a message counts once, by its message id. Transcripts hold no cost field
(a grep for `costUSD` in a real transcript finds nothing), so cost is out of
scope. The new state key is `usage`:
`{"input": N, "output": N, "cache_write": N, "cache_read": N}`.
This resolves the open item "`/usage` per ticket" in `docs/spikes.md`.

Sandbox: `cw status` and `cw watch` run inside the sandbox, not in the
`excludedCommands` list. The sandbox read rule is deny-only, and
`~/.claude/projects` is not on its list, so they can read the transcripts.
The builder confirms this with one real call from a ticket session, and
records the result in `docs/spikes.md`. If the read fails, the stop is
`blocked` with the error. Do not add a sandbox exclusion.

## Delivers
- A `usage` value in the state file, computed from the ticket's transcripts
  by `cw status` and `cw watch` (and `cw status line`), written with the
  existing state update call.
- A usage column in the `cw status` table and in the `cw watch` line: the
  sum of the four counts, in a short form (`1.2M`, `340k`), `-` when the
  ticket has no transcript.
- Edge cases, one by one: a missing or unreadable transcript is skipped,
  never fatal; a half-written last line is skipped; a ticket with several
  transcripts sums them; a message repeated on two lines counts once; an
  old state file with a single `transcript_path` still works.
- A line in `docs/spikes.md` under "`/usage` per ticket": met, and how.

## May edit
- scripts/cw
- scripts/cwlib.py
- tests/smoke.sh
- docs/spikes.md
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/hook.py
- templates/settings.json (no new sandbox exclusions)
- skills/

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first: a
  fixture transcript with known counts gives the exact total; a duplicate
  message counts once; a missing transcript prints `-`; the usage column
  shows in `cw status` and `cw watch --once`.
- `bash scripts/validate.sh` passes.
