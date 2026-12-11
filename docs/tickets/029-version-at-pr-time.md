# 029: `cw pr` sets the version; the `version` check requires an increase
Blocked by: none
Builder: claude
Effort: high
Issue: #66
Spec: docs/specs/merge-queue.md

## Data shape
Today the build bumps `.claude-plugin/plugin.json` by hand, and
`scripts/check-version.sh` only requires the version to differ from `main`.
Two parallel tickets can then set the same version. After this ticket, the
build never chooses a version: `cw pr` sets it to **one patch above
`origin/main`** when it pushes, and the `version` check requires the PR's
version to be higher than `main`'s.

Bootstrap: this ticket is built by the plugin installed now, which does not
set the version. Bump `plugin.json` by hand once, as today.

## Delivers
- One function in `scripts/cwlib.py` gives "one patch above the version on
  `origin/main`" (`0.2.12` -> `0.2.13`). Order versions with
  `cwlib.ver_key`, not `sort -V`: `0.10.0 > 0.9.0` and
  `0.2.0 > 0.2.0-rc10`. A pre-release on main (`0.3.0-rc2`) gives a version
  that `ver_key` puts above it; state the rule you pick in a comment.
  `cw sync` (ticket 032) reuses this function.
- `cw pr NNN`, before it pushes, sets the `version` field of
  `.claude-plugin/plugin.json` to that value and commits only that change
  (message `Version <v>`). It changes nothing when the file already holds the
  value, so a second `cw pr` adds no empty commit. No
  `.claude-plugin/plugin.json`: skip the step, no error.
- `scripts/check-version.sh`: keep the guard (the check runs only when
  `skills/`, `hooks/`, `scripts/` or `.claude-plugin/` changed). Replace
  "must differ" with "must be higher than the base's", by the same
  `ver_key` order. No `plugin.json`: pass. Its error names both versions.
- The `version` job in `.github/workflows/ci.yml` keeps its job id `version`.
  Do not change the workflow's `on:` block (ticket 030 owns it).
- The Stop-hook backstop and the scope check in `scripts/hook.py` accept a
  diff of `.claude-plugin/plugin.json` that changes only the `version` line,
  even when `plugin.json` is not in May edit. Any other change to that file
  is still out of scope.
- `cw ci` joins the canonical form: add `ci` to `CW_CALL` and `CW_CANON` in
  `scripts/hook.py`. Add its `excludedCommands` entries to
  `templates/settings.json`: plain, quoted and `rtk` forms, like `restack`.
  The CI watch can then read CI logs with no manual step.
- Every `deny` rule stays as it is, `gh pr merge` in every form included.
- `skills/build/SKILL.md` drops any step that bumps the version; step 7 says
  `cw pr` sets it.
- `AGENTS.md`'s Release line says `cw pr` sets the version.

Edge cases, one by one: equal version fails; lower fails; higher passes;
`0.10.0` over `0.9.0` passes; `0.2.0` over `0.2.0-rc10` passes; no
`plugin.json` skips (both `cw pr` and the check); `cw pr` run twice makes
one version commit; a docs-only diff still passes the check with no bump.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/check-version.sh
- scripts/hook.py
- templates/settings.json
- skills/build/SKILL.md
- AGENTS.md
- tests/smoke.sh
- tests/e2e.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- The `on:` block of `.github/workflows/ci.yml` and `.github/workflows/check.yml`.
- Any `deny` rule: no rule is removed or loosened.
- `scripts/setup.py`, `skills/tickets/`.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first:
  `check-version.sh` fails on equal and on lower, passes on higher, on
  `0.10.0` over `0.9.0` and on `0.2.0` over `0.2.0-rc10`, passes with no
  `plugin.json`; `cw pr` against the stub `gh` and a bare remote pushes
  `plugin.json` at main's version plus one patch, and a second run adds no
  commit; `cw pr` in a repo with no `plugin.json` pushes with no version
  commit; the backstop accepts a version-only `plugin.json` diff and still
  rejects any other `plugin.json` edit; `hook.py` accepts the canonical
  `cw ci` call; the settings test finds the `cw ci` exclusion and its `rtk`
  twin, and still sees every deny rule.
- `bash tests/e2e.sh stub`: the ticket's PR branch holds main's version plus
  one patch.
- `bash scripts/validate.sh` and `./check full` pass.
