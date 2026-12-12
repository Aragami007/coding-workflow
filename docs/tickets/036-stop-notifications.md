# 036: Notify on `pr` and `blocked-*`: ntfy, desktop and tmux
Blocked by: #035
Builder: claude
Effort: medium
Issue: #78
Spec: docs/specs/unattended-runs.md

## Data shape
A session **needs the user** when its phase becomes `pr` or any
`blocked-*` (035 adds `blocked-timeout` and `blocked-budget`). Today the user
finds out only by looking at `cw watch`.

## Delivers
- When a ticket's phase changes to `pr` or `blocked-*`, once per change:
  - ntfy: POST to `https://ntfy.sh/<topic>`; the title and the body are
    `<NNN> <phase>` and nothing else (the spec: ntfy.sh is public).
  - desktop: `notify-send "<NNN> <phase>"`.
  - tmux: when the session runs inside tmux, rename its window to `NNN!`
    and set the window's alert flag (tmux sets none on the window you are
    looking at; the `!` still marks it).
  Each channel is skipped silently when not set up; a failed send never
  blocks the session.
- `cw notify setup` writes a long random topic to
  `~/.config/coding-workflow/ntfy-topic` (mode 600) and prints it with the
  steps: install the ntfy app, subscribe to that topic. `cw notify test`
  sends one test message on every set-up channel.
- `cw doctor` reports each channel: ok, or not set up with the command to set
  it up (a channel not set up is not a FAIL).
- If ntfy cannot be made reliable in this ticket, ship desktop and tmux only
  and say so in the PR's Merge Danger.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/hook.py
- templates/settings.json
- GLOSSARY.md
- docs/design.md
- README.md
- tests/smoke.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- Any `deny` rule.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, with
  stub `curl`, `notify-send` and `tmux`: a phase change to `pr` sends one
  message per set-up channel and none for an unchanged phase; no topic file
  skips ntfy without error; a failing `curl` does not block; the message has
  no diff text; `cw notify setup` writes a mode-600 topic file; `cw doctor`
  lists the three channels.
