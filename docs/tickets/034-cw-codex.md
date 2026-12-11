# 034: `cw codex NNN` starts a Codex build outside the sandbox
Blocked by: #028
Builder: claude
Effort: high
Issue: #76
Spec: docs/specs/unattended-runs.md

## Data shape
A **Codex build** today is `/codex:rescue --background` from build step 3.
The rescue agent words its own command, so it can miss the sandbox
exclusion; ticket 023 failed with ENOENT under `~/.claude/plugins/data`,
where the Codex plugin keeps job state. `cw codex NNN` is the one canonical
call, like `cw review` and `cw pr`.

## Delivers
- `cw codex NNN`: runs the Codex companion's task (the same companion
  `cw review` finds) in the ticket's worktree, outside the sandbox, with the
  brief = the ticket file plus "read <plugin>/skills/ponytail/SKILL.md
  first". It waits for the job, prints Codex's final report verbatim, and
  records the job id in the state (`codex_job`).
- Refuses, changing nothing: no worktree; the ticket's builder is not
  `codex`; no companion installed (names `/codex:setup`).
- Codex fails or times out: exit non-zero, `phase=blocked-build`, print the
  error tail. Never switches the ticket to a Claude build.
- `codex` joins the canonical form (`CW_CALL`, `CW_CANON`) and gets its
  `excludedCommands` entries: plain, quoted and `rtk` forms.
- Build step 3 for `codex`: run `cw codex NNN` (own Bash call, exactly as
  written, long timeout); `blocked-build` means stop and tell the user.
- GLOSSARY: `blocked-build` in Phase and Blocked phase; `cw watch` shows it
  as NEEDS YOU.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/hook.py
- templates/settings.json
- skills/build/SKILL.md
- GLOSSARY.md
- docs/design.md
- tests/smoke.sh
- tests/e2e.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- Any `deny` rule.
- `cw review`'s vendor choice.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, with a
  stub `node` companion: `cw codex` runs the task in the worktree with the
  ticket brief; a non-zero companion sets `blocked-build`; a Claude-built
  ticket is refused; the settings test finds the `cw codex` exclusion and its
  `rtk` twin; `hook.py` blocks a non-canonical `cw codex` call.
- `bash tests/e2e.sh stub` builds one Codex ticket through `cw codex`.
