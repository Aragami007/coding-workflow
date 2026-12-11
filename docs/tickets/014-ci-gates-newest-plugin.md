# 014: Gates in CI, not in pushes; cw always runs the newest plugin
Blocked by: #013
Builder: claude
Effort: high
Issue: #21

Two core defects: push-time checks run inside the agent's sandbox and give
environment-dependent results, and `cw` plus sessions run a stale plugin
version. Test-first. Bump .claude-plugin/plugin.json.

## Data shape
- One validation script, scripts/validate.sh, used by CI only: runs
  `claude plugin validate . --strict --json` and applies 013's accepted-warning
  filter (exactly the CLAUDE.md-at-root warning).
- `cw` on PATH is a stable shim that resolves the newest installed plugin
  version at run time.

## Delivers
1. CI: a `validate` job in .github/workflows/check.yml that installs the
   Claude Code CLI (npm), sets CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 and
   runs scripts/validate.sh. Move 013's filter there.
2. .githooks/pre-push keeps only fast, environment-independent checks
   (scripts/check-version.sh). No smoke run, no `claude` CLI. Remove
   CW_NO_VALIDATE everywhere it is no longer needed.
3. scripts/cw-shim: finds every
   `~/.claude/plugins/cache/coding-workflow/code/*/scripts/cw`, picks the
   highest version (semver order, rc below release), and execs it with the
   same arguments. setup-workflow and README tell users to link the shim, not
   a versioned folder.
4. `cw doctor`: prints one line each for the plugin version cw runs from, the
   newest installed version, whether ~/.local/bin/cw is the shim, Codex plugin
   present, `gh auth status` (outside the sandbox), and branch protection on
   main (required checks list). Exits non-zero if any line fails.
5. `cw next` adds "Run `cw doctor`" when cw runs from a version older than the
   newest installed one.

## May edit
- .github/workflows/check.yml
- .githooks/pre-push
- scripts/validate.sh
- scripts/cw-shim
- scripts/cw
- scripts/cwlib.py
- check
- tests/smoke.sh
- README.md
- skills/setup-workflow/SKILL.md
- docs/spikes.md
- .claude-plugin/plugin.json

## Must not touch
- other skills, templates/settings.json, scripts/hook.py

## Check
New smoke cases, failing first:
- the shim picks 0.2.0 over 0.2.0-rc5 and 0.2.0-rc10 over 0.2.0-rc9, and
  passes arguments through.
- pre-push makes no `claude` call (stub claude that fails if called) and no
  smoke run.
- scripts/validate.sh passes on the CLAUDE.md-only warning and fails on any
  other warning or error (stub claude printing JSON).
- `cw doctor` fails when cw runs from an older version than the newest
  installed (two fixture version folders).
Then ./check full passes, and after merging, add `validate` to branch
protection's required checks.
