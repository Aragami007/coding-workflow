# coding-workflow

Claude Code plugin `code`. Claude drives every phase, Codex builds or reviews per ticket, you always merge. Full design: [docs/design.md](docs/design.md).

## Install
```text
/plugin marketplace add Aragami007/coding-workflow
/plugin install code@coding-workflow
/plugin marketplace add openai/codex-plugin-cc
/plugin install codex@openai-codex
```
Put the `cw` shim on your PATH: `install -m755 <plugin dir>/scripts/cw-shim ~/.local/bin/cw`. Copy it; do not link it. A link would point into one versioned folder, but the shim runs the newest installed plugin version each time. Log `gh` in with its token in a file, not the system keyring: `gh auth login --insecure-storage`. Ticket sessions push and open PRs from inside Claude Code's sandbox, which can read `~/.config/gh/hosts.yml` but not the keyring. After an update, run `cw doctor` yourself, outside the sandbox (it calls `gh`).

## Flow
`/code:setup-workflow` (once per repo) → `/code:grill-with-docs` → `/code:to-spec` → `/code:tickets` → `cw start NNN` (runs `/code:build NNN` in `.worktrees/ticket-NNN`) → you merge → `cw clean` → `/code:retro`.
`cw watch` shows the dashboard.
Repo set up with an older plugin version? Run `python3 <plugin dir>/scripts/setup.py --refresh` to add the template's new settings entries. `cw doctor` tells you when.

## Develop
```bash
bash tests/smoke.sh
bash scripts/validate.sh   # CI runs this; it needs the claude CLI and network
```
Status: v0.1. Phase 0 spikes ([docs/spikes.md](docs/spikes.md)) and the phase 9 dogfood run are still open.
