# 039: `cw doctor --sandbox` probes the sandbox boundary
Blocked by: #034
Builder: claude
Effort: high
Issue: #81
Spec: docs/specs/unattended-runs.md

## Data shape
Most failures in this project came from the sandbox boundary (012 exclusion
matching, 023 ENOENT, placeholder files, `validate.sh` in a session), found
mid-ticket. Claude Code, the Codex plugin and `gh` update on their own
schedule and can move that boundary.

## Delivers
- `cw doctor --sandbox`, run by the user outside the sandbox: makes a scratch
  repo with `setup.py`, starts one short headless Claude session there with
  the same sandbox settings ticket sessions use, and probes:
  - each excluded command in its canonical form (`cw pr`, `review`, `ci`,
    `restack`, `codex`, `issues`, the Codex companion) runs outside the
    sandbox (a marker it writes outside the worktree appears);
  - writes that must be refused are refused: `.git/config`, a file outside
    the worktree, `~/.ssh`;
  - `gh auth status` works from inside the session.
  Each probe prints one line, then `sandbox: ok` or the failing probes.
  The scratch repo is removed afterwards.
- `tests/e2e.sh real` runs it first and stops on a FAIL.
- `cw doctor` (plain) suggests `cw doctor --sandbox` when the installed
  Claude Code version differs from the one last probed (kept in
  `~/.config/coding-workflow/sandbox-probed`).

## May edit
- scripts/cw
- scripts/cwlib.py
- tests/e2e.sh
- tests/smoke.sh
- README.md
- docs/design.md
- .claude-plugin/plugin.json (version bump)

## Must not touch
- templates/settings.json: the probe uses it as it is.
- Any `deny` rule.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, with a
  stub `claude` that replays probe results: all probes passing prints
  `sandbox: ok`; one exclusion running sandboxed prints FAIL naming it; a
  refused write that succeeded prints FAIL; plain `cw doctor` suggests the
  probe after a Claude Code version change.
- The user runs `cw doctor --sandbox` once on the real machine; its output
  goes in the PR's Evidence.
