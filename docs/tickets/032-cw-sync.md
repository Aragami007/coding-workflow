# 032: `cw sync` keeps ticket PRs up to date with `main`; `cw watch` runs it
Blocked by: #029
Builder: claude
Effort: high
Issue: #69
Spec: docs/specs/merge-queue.md

## Data shape
**Sync**: `cw sync [NNN]` brings an open ticket PR that is behind `main` up
to date. It merges `origin/main` into `ticket/NNN` (no rebase), sets the
version, runs `./check full` and pushes with no force. Sync is not Restack:
Restack rebases and pushes with `--force-with-lease`; Sync merges and never
rewrites history.

New Blocked phase: `blocked-sync`. Sync stopped and left the branch as it
was; the user decides.

## Delivers
`cw sync` handles every open ticket PR; `cw sync NNN` handles one.
- It handles only tickets at phase `pr`, `ci` or `ci-pass`, whose worktree
  has no uncommitted changes and whose session is not live. It skips each
  other ticket and prints why (one line each).
- A stacked ticket whose blocker has merged goes through `cw restack NNN`,
  not a merge. `cw restack` sets the version to main's plus one patch
  (029's function) before its push, like `cw pr`: after 029 a rebased plugin
  ticket otherwise fails the `version` check and the local pre-push hook
  (029 review finding P1).
- For each PR behind `main`, in its worktree, in order:
  1. `git fetch origin`; record the old tip; `git merge origin/main`.
  2. A conflict only on the `version` line of `.claude-plugin/plugin.json`:
     resolve it by setting main's version plus one patch (029's function).
  3. Set the version to main's version plus one patch.
  4. Run `./check full`.
  5. `git push origin ticket/NNN` with no force.
- Any other conflict: `git merge --abort`, branch exactly as it was,
  `phase=blocked-sync`, print the conflicting files and the PR link.
- A failing `./check full`: reset to the old tip, push nothing,
  `phase=blocked-sync`, print the failure.
- A PR not behind `main`: nothing changes. A second run is a no-op.
- No `plugin.json`: skip steps 2 and 3.
- `cw watch` records the `origin/main` tip on each poll. When it moves, it
  runs `cw sync` and prints its lines. `cw watch` shows `blocked-sync` as
  NEEDS YOU.
- `sync` joins the canonical form (`CW_CALL`, `CW_CANON` in
  `scripts/hook.py`) and gets its `excludedCommands` entries in
  `templates/settings.json`: plain, quoted and `rtk` forms.
- `skills/build/SKILL.md` step 8: `BEHIND` no longer stops (`cw sync`
  handles it); `CONFLICTING` still stops.
- `GLOSSARY.md`: a Sync entry, set apart from Restack. Phase and Blocked
  phase list `ci`, `ci-pass`, `blocked-ci` and `blocked-sync`.

Edge cases, one by one: clean merge; version-only conflict resolved; real
conflict; failing `./check full`; stacked ticket sent to restack; live
session skipped; dirty worktree skipped; phase before `pr` skipped; second
run is a no-op.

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
- `cw restack`'s behaviour, except the version step above: `cw sync` only calls it.
- `.github/workflows/`.
- Any `deny` rule: no rule is removed or loosened. `cw sync` never pushes
  with force and never pushes a ref named `main`.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, against
  the stub `gh` and a bare remote: a clean merge pushes a merge commit with
  main's version plus one patch and no force; a version-only conflict is
  resolved; a real conflict leaves the branch tip unchanged and sets
  `blocked-sync`; a failing `./check full` pushes nothing and sets
  `blocked-sync`; a stacked ticket with a merged blocker goes to restack; a
  live session and a dirty worktree are skipped with a reason; a second run
  changes no tip; `cw watch --once` runs sync after the `origin/main` tip
  moves; the settings test finds the `cw sync` exclusion and its `rtk` twin.
- `bash tests/e2e.sh stub`: a ticket PR left behind by another merge is
  synced and its version is main's plus one patch.
- `bash scripts/validate.sh` and `./check full` pass.
