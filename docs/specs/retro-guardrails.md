# Spec: guardrails from the e2e-real retro (session a5908e3b)

`e2e real` found two bugs that no cheaper check caught. This spec closes
the gaps it exposed.

## Done when
1. A ruff release with new default rules cannot fail a fresh repo's
   `./check full`, and a CI step that needs no claude proves a fresh repo
   passes its own check with real `uv`.
2. AGENTS.md points at the release check CI runs (`scripts/validate.sh`),
   not at a raw command that always fails.
3. `setup.py --refresh` brings the plugin's own `.code/` files up to date in
   a repo set up earlier.
4. `e2e real` stops itself after a time limit, keeps the fixture, and says
   so; it never hangs for 30+ minutes again.

## Tickets
- 018 (Claude): fixed ruff rules in the skeleton; fresh-repo check in CI.
- 019 (Codex): AGENTS.md release-check pointer.
- 020 (Claude, after 018): `--refresh` updates `.code/`.
- 021 (Claude): time limit for `e2e real`.

018, 019 and 021 can run in parallel. 020 waits for 018: both edit
tests/smoke.sh and bump .claude-plugin/plugin.json.

## Out of scope
Pinning other dev tools (pytest, basedpyright). The TypeScript skeleton.
