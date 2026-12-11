# coding-workflow

Claude Code plugin `code`. Claude drives every phase, Codex builds or reviews per ticket, you always merge. Full design: [docs/design.md](docs/design.md).

## Install
```text
/plugin marketplace add Aragami007/coding-workflow
/plugin install code@coding-workflow
/plugin marketplace add openai/codex-plugin-cc
/plugin install codex@openai-codex
```
Put the `cw` shim on your PATH: `install -m755 <plugin dir>/scripts/cw-shim ~/.local/bin/cw`. Copy it; do not link it. A link would point into one versioned folder, but the shim runs the newest installed plugin version each time. After an update, run `cw doctor` yourself, outside the sandbox (it calls `gh`).

## Flow
`/code:setup-workflow` (once per repo) → `/code:grill-with-docs` → `/code:to-spec` → `/code:tickets` → `cw start NNN` (runs `/code:build NNN` in `.worktrees/ticket-NNN`) → you merge → `cw clean` → `/code:retro`.
`cw watch` shows the dashboard.

## Develop
```bash
bash tests/smoke.sh
bash scripts/validate.sh   # CI runs this; it needs the claude CLI and network
```
Status: v0.1. Phase 0 spikes ([docs/spikes.md](docs/spikes.md)) and the phase 9 dogfood run are still open.
