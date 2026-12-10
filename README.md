# coding-workflow

Claude Code plugin `code`. Claude drives every phase, Codex builds or reviews per ticket, you always merge. Full design: [docs/design.md](docs/design.md).

## Install
```text
/plugin marketplace add Aragami007/coding-workflow
/plugin install code@coding-workflow
/plugin marketplace add openai/codex-plugin-cc
/plugin install codex@openai-codex
```
Put `cw` on your PATH: `ln -s <plugin dir>/scripts/cw ~/.local/bin/cw`.

## Flow
`/code:setup-workflow` (once per repo) → `/code:grill-with-docs` → `/code:to-spec` → `/code:tickets` → `cw start NNN` (runs `/code:build NNN` in `.worktrees/ticket-NNN`) → you merge → `cw clean` → `/code:retro`.
`cw watch` shows the dashboard.

## Develop
```bash
claude plugin validate . --strict
bash tests/smoke.sh
```
Status: v0.1. Phase 0 spikes ([docs/spikes.md](docs/spikes.md)) and the phase 9 dogfood run are still open.
