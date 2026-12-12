# 033: Auto-merge workflow, `hold` label, `cw hold` and `cw doctor` checks
Blocked by: #029, #030, #031, #032, #040
Builder: claude
Effort: high
Issue: #70
Spec: docs/specs/merge-queue.md

## Data shape
This ticket switches the queue on, so it comes last: every gate
(`version`, `spec-compliance`, `blockers`, `cw sync`) exists first.

GitHub auto-merge does the merge. A workflow arms it with `GITHUB_TOKEN` on
`ticket/*` PRs into `main`; sessions never arm it and never merge.

**Hold**: the `hold` label on a ticket PR. While it is there, the workflow
keeps auto-merge disarmed. `cw hold NNN` adds it; `cw hold NNN --off`
removes it.

The Merger changes: the queue merges ticket PRs; the user still merges
docs PRs and `fix/*` PRs.

## Delivers
- `.github/workflows/automerge.yml`, on `pull_request` types `opened`,
  `reopened`, `synchronize`, `ready_for_review`, `labeled` and `unlabeled`,
  only for `ticket/*` heads whose base is `main`:
  - Arm job: no `hold` label -> enable auto-merge, merge-commit method,
    with `GITHUB_TOKEN`.
  - Disarm job: `hold` label -> disable auto-merge.
  - A PR whose base is not `main` (a stacked PR on `ticket/MMM`) is never
    armed.
- `cw hold NNN` adds `hold` to the ticket's open PR and creates the label
  when the repo lacks it. `cw hold NNN --off` removes it. It changes only the
  label. No open PR: exit non-zero, change nothing.
- `hold` joins the canonical form (`CW_CALL`, `CW_CANON`) and gets its
  `excludedCommands` entries: plain, quoted and `rtk` forms.
- `cw watch` shows a held PR as HOLD.
- `cw doctor` gets two checks:
  - the repo allows auto-merge;
  - branch protection on `main` requires branches to be up to date and lists
    `spec-compliance`, `version` and `blockers`, plus the repo's other CI
    jobs (`checks`, `validate`, `fresh-repo` here) so auto-merge never merges
    past a red job. With no `plugin.json`, `version` is not required.
- `cw doctor --fix`, run by the user outside the sandbox, makes a repo match
  those two checks, so every new repo is protected with one command:
  - turns on "Allow auto-merge" for the repo;
  - sets branch protection on `main`: required checks = every job of the
    `pull_request` workflows in `.github/workflows/` (the ones `setup.py`
    installed, `automerge.yml` excluded), plus any checks already required
    (it adds, never removes); branches must be up to date; admins included;
    no force-push, no deletion.
  - Prints each change it made, then the normal doctor report. Changes
    nothing when everything already matches. Without admin rights on the
    repo, it says so and changes nothing.
  - `/code:setup-workflow`'s manual-steps list replaces the branch-protection
    step with `cw doctor --fix`.
- Templates for a new repo: `scripts/setup.py` installs `automerge.yml` and
  the check workflows from `templates/ci/`. A new repo's CI has no plugin
  checkout, so setup also copies the three check scripts
  (`check-version.sh`, `check-spec-compliance.sh`, `check-blockers.sh`) into
  the repo, and the template workflows call those copies. Be ambitious:
  `cw sync` and the fingerprint must work the same in a new repo.
- The gates run trusted code: the `version`, `spec-compliance` and `blockers`
  jobs check out the PR head for its files but run `check-version.sh`,
  `check-spec-compliance.sh` and `check-blockers.sh` from the base branch
  (`main`), so a PR cannot loosen its own gate before auto-merge trusts it.
  (Review finding on 029, 031 and 030: today each job runs the PR's copy.)
- Every `deny` rule stays, `gh pr merge` in every form included.
- Docs:
  - `GLOSSARY.md`: a Hold entry; the Merger entry says the queue merges
    ticket PRs; the header line no longer says the user merges every PR.
  - `docs/design.md`: the Merger row and step 7; the line that says the
    `gh pr merge` deny rule keeps merging the user's job; the
    branch-protection lines (up to date required, the three checks listed,
    auto-merge allowed).
  - `skills/build/SKILL.md` last line: "the queue merges it;
    `cw hold NNN` stops it".
- The e2e stub `gh` grows labels (add, remove, create), the auto-merge arm
  and disarm state, `mergeStateStatus`, and a merge step that merges an
  armed, green, up-to-date PR into the bare remote's `main` with a merge
  commit.

Edge cases, one by one: `hold` label missing (created); `--off` with no
label (no error); a stacked PR (never armed); doctor with auto-merge off
(fails, says how to fix); doctor with a missing check (names it); doctor in
a repo with no `plugin.json` (does not require `version`).

## May edit
- .github/workflows/automerge.yml
- .github/workflows/ci.yml (the user's one-time exception: only the three gate jobs, to run `main`'s scripts)
- templates/ci/
- scripts/cw
- scripts/cwlib.py
- scripts/hook.py
- scripts/setup.py
- templates/settings.json
- skills/build/SKILL.md
- skills/setup-workflow/SKILL.md
- GLOSSARY.md
- docs/design.md
- README.md
- tests/smoke.sh
- tests/e2e.sh
- tests/fresh-repo.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- `scripts/check-version.sh`, `scripts/check-spec-compliance.sh`,
  `scripts/check-blockers.sh`: copy them, do not change them.
- `.github/workflows/ci.yml`, except the trusted-gate change in May edit (the user allowed that one exception).
- Any `deny` rule: no rule is removed or loosened.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, with the
  stub `gh`: `cw hold` adds the label, creates it when missing, `--off`
  removes it, no open PR changes nothing; `cw doctor` reports auto-merge off
  and a missing required check, and does not require `version` with no
  `plugin.json`; `cw doctor --fix` sends one protection update holding the
  workflow jobs plus the existing required checks, strict on, and turns on
  auto-merge, sends nothing when all already match, and changes nothing
  without admin rights; `hook.py` still denies `gh pr merge`; the settings test
  finds the `cw hold` exclusion and its `rtk` twin.
- `bash tests/e2e.sh stub`: two parallel tickets and one stacked ticket reach
  `pr` and merge through the queue in a valid order (the stacked one last),
  each merge raises the version on `main`; a PR with `hold` waits until
  `cw hold NNN --off`; a PR whose reviewer says `spec: fail` stops at
  `blocked-review` and never merges.
- A smoke or e2e case: a PR that edits `scripts/check-spec-compliance.sh`
  to always pass still fails the `spec-compliance` job.
- `bash tests/fresh-repo.sh` installs `automerge.yml`, the check workflows
  and the three check scripts.
- `bash scripts/validate.sh` and `./check full` pass.
