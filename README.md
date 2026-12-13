# coding-workflow

Claude Code plugin `code`. Claude drives every phase and reviews each ticket in a fresh context; Codex builds or reviews only when you ask for it; you always merge. Full design: [docs/design.md](docs/design.md).

## Install
```text
/plugin marketplace add Aragami007/coding-workflow
/plugin install code@coding-workflow
/plugin marketplace add openai/codex-plugin-cc
/plugin install codex@openai-codex
```
Put the `cw` shim on your PATH: `install -m755 <plugin dir>/scripts/cw-shim ~/.local/bin/cw`. Copy it; do not link it. A link would point into one versioned folder, but the shim runs the newest installed plugin version each time. Log `gh` in with its token in a file, not the system keyring: `gh auth login --insecure-storage`. Ticket sessions push and open PRs from inside Claude Code's sandbox, which can read `~/.config/gh/hosts.yml` but not the keyring. After an update, run `cw doctor` yourself, outside the sandbox (it calls `gh`). In a new repo, push the workflows to `main` and run `cw doctor --fix` once: it allows auto-merge and protects `main` so the merge queue is safe.

## Flow
`/code:setup-workflow` (once per repo) → `/code:grill-with-docs` → `/code:to-spec` → `/code:tickets` → `cw start NNN` (runs `/code:build NNN` in `.worktrees/ticket-NNN`) → the queue merges the PR (`cw hold NNN` stops it) → `cw clean` → `/code:retro`.
`cw watch` shows the dashboard. `cw run NNN [NNN ...] [--max N] [--once] [--dry-run]` starts the named tickets wave by wave in tmux windows (window `NNN`, renamed `NNN!` when blocked or when its start failed); `--dry-run` prints the waves. From a plain terminal it opens tmux session `cw-<repo folder>`, runs its loop in window `cw-run` and attaches you (Ctrl-b d to leave it running, `tmux attach -t cw-<repo folder>` to come back); inside tmux it uses your current session. It also opens a window `watch` running `cw watch`, which merges main into a PR that fell behind, so the next PR can auto-merge (`--no-watch` skips it). Reviews are same-vendor by default; add `--cross-vendor-review` to `cw start` or `cw run` to have Codex review a Claude build.

To be told when a ticket needs you (`pr` or `blocked-*`), run `cw notify setup`, install the ntfy app and subscribe to the printed topic, then run `cw notify test`. The push holds the ticket number and phase only. Desktop notifications need `notify-send`; a session inside tmux also gets its window marked `NNN!`. `cw doctor` shows which of the three are set up.

After `claude update` or a plugin update, run `cw doctor --sandbox` in your own shell, outside the sandbox. It starts one short headless Claude session in a scratch repo and checks the sandbox boundary: one line per probe, then `sandbox: ok` or the failing probes. Plain `cw doctor` suggests it when the Claude Code version changed since the last pass.
Repo set up with an older plugin version? Run `python3 <plugin dir>/scripts/setup.py --refresh` to add the template's new settings entries. `cw doctor` tells you when.

## Develop
```bash
bash tests/smoke.sh
bash scripts/validate.sh   # CI runs this; it needs the claude CLI and network
```
Status: v0.2.0 ([spec](docs/specs/0.2.0.md), evidence in [docs/spikes.md](docs/spikes.md)).
