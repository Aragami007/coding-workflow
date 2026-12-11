# 038: `/code:troubleshoot NNN` diagnoses a stuck ticket from its bundle
Blocked by: #037
Builder: claude
Effort: medium
Issue: #80
Spec: docs/specs/unattended-runs.md

## Data shape
The user's outside helper today follows one method (handoff doc, "Lessons
and known traps"): reproduce in a stripped-down fixture, change one
environment setting at a time until the failure appears, fix it where it
lives, add a test that fails without the fix, record it in `docs/spikes.md`.
This skill makes that method a command.

## Delivers
- `skills/troubleshoot/SKILL.md` (`/code:troubleshoot NNN`), user-invoked,
  run from the main checkout in a session started outside the sandbox
  (`claude --settings '{"sandbox":{"enabled":false}}'`, as the skill says):
  1. Run `cw diagnose NNN` and read the bundle first.
  2. State one hypothesis at a time, with the evidence for it.
  3. Reproduce in a scratch fixture, never in the ticket's worktree; change
     one setting at a time.
  4. On a confirmed cause: fix it where it lives, on a `fix/*` branch, with a
     test that fails first; bump the plugin version when skills/, hooks/,
     scripts/ or .claude-plugin/ change; add a `docs/spikes.md` entry; give
     the user a `gh pr create` command. Never merge, never push to main.
  5. Stop after 3 hypotheses that did not hold, and report each with its
     evidence.
- Registered in `plugin.json`; GLOSSARY: Evidence bundle, Troubleshoot.

## May edit
- skills/troubleshoot/
- .claude-plugin/plugin.json
- GLOSSARY.md
- docs/design.md
- tests/smoke.sh

## Must not touch
- scripts/hook.py
- Any `deny` rule.

## Check
- `bash tests/smoke.sh` has no FAIL lines; its skill-registration test sees
  `troubleshoot` in `plugin.json`; the cw-call lint passes on the new skill.
- `bash scripts/validate.sh` passes (CI).
