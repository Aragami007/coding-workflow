# 037: `cw diagnose NNN` writes an evidence bundle for a stuck ticket
Blocked by: #028
Builder: claude
Effort: medium
Issue: #79
Spec: docs/specs/unattended-runs.md

## Data shape
An **evidence bundle** is one folder,
`<state_dir>/diagnose/NNN-<timestamp>/`, with a `README.md` index. It is
what a person or `/code:troubleshoot` (038) needs to understand a stuck
ticket without re-running it.

## Delivers
- `cw diagnose NNN` (no tokens, no network except `gh` for CI) collects:
  the state file; the ticket file; `git status`, `git log -5` and the diff
  stat of the worktree against the review base; the last 200 lines of the
  newest transcript, with the last 20 Bash commands and their exit codes
  pulled out; the hook output it can find; `NNN.pr.md` and `NNN.stop.md` if
  present; for an open PR, the failed CI job logs (`cw ci NNN --log`); the
  environment: versions of claude, the Codex plugin, gh, git, python, the
  plugin version, and the sandbox and permission settings in effect.
- Secrets stay out: never copies `.env*` or `secrets/**`, and masks
  token-like strings (`gh[pousr]_…`, `sk-…`, `Bearer …`) in every file.
- Prints the bundle path and a 5-line summary (phase, last command and exit,
  last error line, CI state, versions).
- Works for every phase, and for a ticket with no worktree (says what is
  missing).

## May edit
- scripts/cw
- scripts/cwlib.py
- GLOSSARY.md
- tests/smoke.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/hook.py
- Any `deny` rule.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first: the
  bundle holds each listed item; a planted `.env` is not copied; a planted
  `ghp_` token in a transcript is masked; no worktree still writes a bundle
  that says so; the summary names the last failing command.
