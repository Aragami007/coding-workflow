# 013: Plugin validate passes --strict with CLAUDE.md at the repo root
Blocked by: none
Builder: claude
Effort: medium
Issue: #20

`claude plugin validate . --strict` fails on main: "root: CLAUDE.md at the plugin
root is not loaded as project context". CLAUDE.md came with the self-host commit
b0dd23f. The pre-push hook runs this command, so every push needs
`CW_NO_VALIDATE=1` until this is fixed. Found while pushing ticket 012.

## Data shape
- The warning is about the plugin root. This repo is both the plugin and a
  project that runs under its own workflow, so it needs CLAUDE.md (which holds
  `@AGENTS.md`) at the root for Claude Code sessions.

## Delivers
- Find out first, and record in docs/spikes.md, whether `claude plugin validate`
  has a way to ignore or accept that file (flag, manifest key or ignore file).
- Pick the smallest fix that keeps the self-host workflow working:
  1. a supported ignore or accept mechanism, else
  2. pre-push drops `--strict` for this one warning (for example, runs validate
     without `--strict` and fails only on errors), else
  3. move the project instructions out of the plugin root.
- `claude plugin validate . --strict` (or the replacement command in pre-push)
  exits 0 on this repo from a normal shell.
- Do not weaken any other validate warning or error.

## May edit
- .githooks/pre-push
- CLAUDE.md
- AGENTS.md
- docs/spikes.md
- .claude-plugin/plugin.json
- tests/smoke.sh

## Must not touch
- templates/, skills/, agents/, scripts/

## Check
- Run `claude plugin validate . --strict` in a normal shell (not the Claude
  sandbox): it exits 0, or the new pre-push command does.
- A smoke case proves pre-push still fails when validate reports a real error
  (stub `claude` that prints an error and exits 1, `CW_NO_VALIDATE` unset).
- `./check full` passes.
