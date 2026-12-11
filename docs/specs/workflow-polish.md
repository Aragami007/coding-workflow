# Spec: workflow polish after the 0.2.0 runs

Four gaps showed up while running the CI watch (022) and the 0.2.0 tickets.
Each one cost a manual step or lost data. This spec closes them.

## Done when
1. `cw issues` creates no issue for a merged ticket, and it fixes an issue
   title that no longer matches its ticket. A second run changes nothing.
2. `cw status` and `cw watch` show each ticket's usage, read from the
   ticket's transcripts and stored in its state file.
3. A retro saves its findings to `docs/retro/YYYY-MM-DD.md`, where the user
   later records which became tickets and which were rejected.
4. `cw restack NNN` rebases a stacked ticket onto `main` after its blocker
   merges, checks it, and pushes it, with no manual `git push --force`.

## Tickets
- 023 (Codex): `cw issues` skips merged tickets and updates titles.
- 024 (Claude): usage per ticket in state, `cw status` and `cw watch`.
- 025 (Claude): retro writes `docs/retro/YYYY-MM-DD.md` (vendored skill patch).
- 026 (Claude, after 022): `cw restack NNN`.

023, 024 and 025 do not depend on each other and can run in parallel.
Expect small merge conflicts between them: all three bump
`.claude-plugin/plugin.json`, and 023 and 024 both touch `tests/smoke.sh`
and `scripts/cwlib.py`. Resolve them on the second merge; none changes the
other's behaviour.
026 waits for 022 because both change `skills/build/SKILL.md`: the CI watch
hands a "main moved" failure to `cw restack` later.

## Out of scope
- Cost in dollars: transcripts carry token counts only.
- Calling `cw restack` from the CI watch (a later ticket).
- Retro entries for tickets built before this spec.
