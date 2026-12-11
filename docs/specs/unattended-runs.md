# Spec: ready for unattended runs

Decided with the user on 2026-12-12. Build after ticket 028 (`cw run`).

## Goal
Ticket sessions can run without the user watching: Codex builds start
reliably, no session runs or spends without bound, the user hears when a
session needs them, and a stuck ticket can be diagnosed by a command instead
of an outside helper. The sandbox boundary is checked whenever tools update.

## Decisions
1. **`cw codex NNN`** starts the Codex build outside the sandbox, in one
   canonical command, with the ticket as the brief. Build step 3 calls it
   instead of `/codex:rescue` (ticket 023 failed with ENOENT under
   `~/.claude/plugins/data` when the rescue agent worded its own command).
   A failed Codex build stops at a new phase `blocked-build`; the session
   never switches builder by itself.
2. **Time limit and token budget per ticket.** `/code:tickets` (Opus) writes
   `Timeout:` (minutes) and `Budget:` (tokens) into each ticket, sized to the
   ticket. Ticket lint rejects a timeout over 240 minutes or a budget over
   20M tokens, so a typo cannot switch the guard off. A session that reaches
   either limit stops at `blocked-timeout` or `blocked-budget` with a
   one-paragraph summary of where it stands.
3. **Notifications** when a session stops on `pr` or any `blocked-*`:
   a phone push through ntfy (public ntfy.sh, a long random topic the user
   keeps private; the message is the ticket number and phase only, never
   code), a desktop notification (`notify-send`), and a marked tmux window.
   Each channel is skipped when not set up; `cw doctor` reports which are.
   If ntfy proves awkward, the ticket ships desktop and tmux only.
4. **`cw diagnose NNN`** writes one evidence bundle for a stuck ticket with
   no tokens spent: state file, transcript tail, last commands and their
   exit codes, hook output, CI logs, the ticket, and the environment
   (versions of claude, codex plugin, gh, git; sandbox settings).
5. **`/code:troubleshoot NNN`**: a fresh session outside the sandbox reads
   the bundle, reproduces the failure in a stripped-down fixture, changes one
   environment setting at a time, fixes it where it lives with a test that
   fails first, adds a `docs/spikes.md` entry, and stops after 3 hypotheses
   that did not hold, reporting them.
6. **`cw doctor --sandbox`**: a headless probe session in a scratch repo,
   with the settings ticket sessions use, runs each excluded command in its
   canonical form and confirms it runs outside the sandbox, and tries the
   writes that must be refused (`.git/config`, outside the worktree). One
   line per probe, then ok or FAIL. Run after any `claude update` or plugin
   update; `tests/e2e.sh real` calls it.

## Out of scope
Phone pushes through anything but ntfy; a self-hosted ntfy server; changing
any `deny` rule.

## Done when
Each ticket's Check passes; `./check full`, `bash tests/e2e.sh stub` and
`scripts/validate.sh` (CI) pass; GLOSSARY and docs/design.md name the new
phases and commands.
