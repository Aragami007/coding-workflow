# Spec: merge queue

Every ticket PR that complies with its spec merges with no click from the user,
in a valid order, with no version conflicts. This replaces backlog item 1 in
the handoff.

## Done when
1. In the `tests/e2e.sh stub` stage, two parallel tickets and one stacked
   ticket reach `pr`. They merge through the queue in a valid order, with
   increasing versions.
2. In the same stage, a PR with the `hold` label waits, and a non-compliant PR
   stops at `blocked-review`.
3. `tests/smoke.sh` covers each new check (`spec-compliance`, `version`,
   `blockers`), `cw sync` and `cw hold`.
4. `./check full` and `scripts/validate.sh` pass.
5. `docs/design.md` and `GLOSSARY.md` are updated. The glossary has entries for
   Spec compliance, Fingerprint, Sync and Hold.

## Problem Statement

Today the user must merge every ticket PR by hand. A PR that passed review and
CI still waits for a click. With parallel tickets, the click order matters: two
PRs set the same plugin version, so the second one conflicts, and a stacked
ticket must wait until its blocker merges. The user must also keep each PR up
to date with `main`. The queue stops whenever the user is away, and most of the
clicks need no judgment.

## Solution

A ticket PR merges by itself when three things are true:

- Its cross-vendor review says the diff complies with the ticket and its spec.
- Its CI checks pass. This includes three new checks that prove compliance, a
  higher version and merged blockers.
- It is up to date with `main`.

GitHub auto-merge does the merge. A workflow arms it with `GITHUB_TOKEN`, and
sessions never arm it. `cw sync` keeps each open ticket PR up to date with
`main` and sets its version. `cw watch` runs `cw sync` when `main` moves.
The user stops one PR with `cw hold NNN` and releases it with
`cw hold NNN --off`. Spec and ticket docs PRs and `fix/*` PRs are still merged
by the user.

## User Stories

1. As the user, I want a compliant ticket PR to merge with no click, so that
   the queue moves while I am away.
2. As the user, I want only `ticket/NNN` PRs to auto-merge, so that docs PRs and
   `fix/*` PRs, which have no ticket to check, always get my eyes.
3. As the user, I want the reviewer to check the diff against the ticket's
   Delivers, May edit and Check, and against its spec, so that "it works" also
   means "it is what we agreed".
4. As the user, I want the PR body to carry one line, `Spec compliance: pass
   <fingerprint>` or `Spec compliance: fail: <reasons>`, so that I can see the
   verdict at a glance.
5. As the driver, I want a fail verdict to go through the fix loop
   (`phase=fixing`, 2 attempts) and then to `blocked-review`, so that a
   non-compliant PR never merges and the user hears about it.
6. As the user, I want the verdict tied to a fingerprint of the ticket's own
   diff, so that a later change to the ticket's code makes the verdict invalid.
7. As the user, I want merging `main` into the branch, or setting the version
   again, to keep the verdict valid, so that a sync does not force a new review.
8. As the user, I want a `spec-compliance` CI check that recomputes the
   fingerprint and matches it to the PR body line, so that a stale or missing
   verdict blocks the merge.
9. As the user, I want a `version` CI check that requires the PR's version to be
   higher than `main`'s, so that two PRs cannot merge with the same version or
   a lower one.
10. As the user, I want a `blockers` CI check that fails until every ticket in
    `Blocked by:` has its PR merged into `main`, so that the merge order follows
    the ticket graph.
11. As the driver, I want `cw pr` to set `plugin.json` to one patch above
    `origin/main` when it pushes, so that the build never chooses a version.
12. As the driver, I want `cw ci` to run outside the sandbox, so that the CI
    watch can read CI logs with no manual step.
13. As the user, I want `cw sync` to bring each open ticket PR that is behind
    `main` up to date: merge `origin/main`, set the version, run
    `./check full` and push with no force. Then GitHub's "up to date" rule is
    met and no history is rewritten.
14. As the user, I want `cw sync` to resolve a conflict that is only on the
    version line by itself, so that parallel tickets do not block on every sync.
15. As the user, I want any other merge conflict to abort, leave the branch as
    it was, set `phase=blocked-sync` and tell me, so that no half-merged branch
    is ever pushed.
16. As the user, I want `cw sync` to use `cw restack` for a stacked ticket whose
    blocker has merged, so that its PR moves to `main` with the blocker's
    commits removed.
17. As the user, I want `cw watch` to run `cw sync` when `main` moves, so that I
    do not have to remember to run it.
18. As the user, I want `cw sync` to leave a ticket alone while its build is
    live or its worktree has changes, so that it never edits under a running
    session.
19. As the user, I want a workflow to arm GitHub auto-merge (merge commit) on
    `ticket/*` PRs into `main`, so that the merge needs no person and no
    session.
20. As the user, I want the workflow to never arm a stacked PR whose base is
    `ticket/MMM`, so that it cannot merge into the blocker's branch.
21. As the user, I want `cw hold NNN` to add the `hold` label, and the workflow
    to disarm auto-merge while the label is there, so that I can stop one PR
    at any time.
22. As the user, I want `cw hold NNN --off` to remove the label, and the
    workflow to arm the PR again, so that the PR rejoins the queue.
23. As the user, I want `cw hold` to create the `hold` label when the repo lacks
    it, so that the first hold works.
24. As the user, I want sessions to still be unable to merge a PR or arm
    auto-merge, with every deny rule kept, so that no model can push work past
    the checks.
25. As the user, I want `cw doctor` to check that the repo allows auto-merge,
    so that a missing setting does not stop the queue with no warning.
26. As the user, I want `cw doctor` to check that branch protection requires
    branches to be up to date and lists the `spec-compliance`, `version` and
    `blockers` checks, so that the merge gate is really enforced.
27. As a user of a new repo, I want `setup-workflow` to install the auto-merge
    workflow and the check workflows from the templates, so that a new repo
    gets the queue with no manual copy.
28. As a user of a repo with no `plugin.json`, I want the version step and the
    `version` check to skip, so that the queue still works.
29. As the user, I want merges to stay merge commits, so that the restack and
    review-base logic still holds.
30. As the user, I want the queue to keep moving even though a merge by
    `GITHUB_TOKEN` triggers no workflow on `main`, so that this known gap does
    not stall the queue.
31. As the user, I want `cw watch` to show `blocked-sync` and held PRs, so that
    I can see which PRs wait for me.
32. As the builder, I want the Stop-hook backstop to accept the version line
    change in `plugin.json`, so that `cw pr` and `cw sync` do not cause a scope
    failure.
33. As the user, I want the e2e stub stage to prove the whole queue, so that a
    later change cannot break the merge order without a failing test.

## Implementation Decisions

### Scope
- Only PRs from `ticket/NNN` branches auto-merge. Spec and ticket docs PRs and
  `fix/*` PRs never auto-merge: they have no ticket, so there is no spec to
  check against.
- This is not GitHub's native merge queue. It is branch protection with "up to
  date" required, GitHub auto-merge, and `cw sync` to keep branches current.

### Spec link
- The ticket template gets a `Spec:` header line that names the spec file. The
  ticket lint requires it on new tickets. `/code:tickets` writes it.
- A ticket with no `Spec:` line is checked against the ticket alone, and the
  verdict line says so in its reasons when it fails.

### Spec compliance
- The cross-vendor review also checks the diff against the ticket's Delivers,
  May edit and Check, and against its spec.
- Claude built: `cw review NNN` makes one call to the Codex companion
  (`adversarial-review --json`). Its focus text asks for the code review
  (correctness, naming against `GLOSSARY.md`, scope against the ticket) and the
  spec compliance verdict: it names the ticket and the spec, and requires a
  final line `spec: pass` or `spec: fail: <reasons>`. The plain companion
  `review` takes no prompt, so it is not used. The user's `--adversarial FOCUS`
  is added to that one focus. This halves the Codex time and quota per review
  (changed in ticket 040).
- The first review of a ticket is full. Every later review of the same ticket
  (a fix round, or a CI fix) is targeted: it gets the previous review's
  findings (state key `spec_findings`) and the diff since the last reviewed
  commit (`spec_tip`), and asks whether those findings are fixed and whether
  anything new broke in the lines that changed. It still ends with the spec
  verdict, and the fingerprint still covers the whole ticket diff. A review
  after a rebase or restack, where the last reviewed commit is gone, is full.
- A Codex usage limit records no verdict and leaves the fix counter as it was.
  `cw review` prints `cw: Codex usage limit; retry after <time>` and exits
  non-zero. It never falls back to a same-vendor review by itself.
- `cw review` refuses unless the worktree has `ticket/NNN` checked out. `cw pr`
  and `cw review` take a per-ticket lock (`<state dir>/NNN.lock`), and `cw pr`
  pushes exactly the commit it validated (`<sha>:refs/heads/ticket/NNN`).
- Codex built: the `reviewer` agent gets the same check and ends its report
  with the same final line.
- `cw` writes the PR body line itself, not the session. It writes the line from
  the parsed verdict and its own fingerprint, and records both in the state
  file. `cw pr` puts the line into the body and replaces an older line.
- A fail verdict sends the ticket to `phase=fixing`. The review has its own
  counter of 1 fix attempt, apart from the CI counter. After the second
  failing verdict, the phase is `blocked-review` and the build stops for the
  user (changed from 2 attempts in ticket 040).

### Fingerprint
- The fingerprint is a hash of the ticket's own diff against its Review base,
  with 3 lines of context and without hunk line numbers or blob ids, so a
  whitespace edit or a moved hunk changes it (`git patch-id --stable` ignored
  both; changed in ticket 030 after review). The diff is read from the reviewed
  commit, not the current `HEAD`. For a PR into `main`, the Review base is
  `merge-base(origin/main, HEAD)`. For a stacked PR, it is the merge-base with
  the PR's base branch. After a restack, both give the same diff.
- The diff leaves out only the top-level `version` of `.claude-plugin/plugin.json`. So
  merging `main` in, or setting the version again, keeps the fingerprint,
  unless `main` changed lines within 3 lines of a ticket hunk: then the verdict
  is stale and the ticket is reviewed again. Any change to the ticket's own code
  changes it.
- One function computes the fingerprint. `cw review`, `cw pr` and the
  `spec-compliance` check all call it.

### CI checks
- Each check is a standalone script, like `check-version.sh` today. The
  workflow only calls it, and smoke runs it directly.
- `spec-compliance`: on `ticket/*` PRs, it recomputes the fingerprint and
  requires the PR body line `Spec compliance: pass <fingerprint>` with the same
  value. On other PRs, it passes.
- `version`: the PR's version must be higher than `main`'s, not only
  different. This replaces the "must change" rule. When the repo has no
  `plugin.json`, the check passes.
- `blockers`: every ticket in `Blocked by:` must have its PR merged into
  `main`. With no blocker, the check passes. It reads PR state with
  `GITHUB_TOKEN`.
- The existing checks stay.
- The checks run on `pull_request` and also on `edited` (the body line can
  change) and `labeled`.

### Version
- `cw pr` sets `.claude-plugin/plugin.json` to one patch above `origin/main`
  when it pushes, and commits that change. The build no longer chooses a
  version, and the build skill drops the bump step.
- `cw sync` sets the same value after each merge of `main`.
- The Stop-hook backstop and the scope check accept a change to that one line.
- In a repo with no `plugin.json`, both skip the version step.

### Sandbox exclusions
- `cw ci`, `cw sync` and `cw hold` are added to `excludedCommands` in the
  settings template, quoted and unquoted, with their rtk twins. This closes
  backlog item 1 (CI watch can read CI logs).
- Every deny rule stays, including `gh pr merge` in all forms. Sessions cannot
  merge or arm auto-merge.

### cw sync
- `cw sync` with no argument handles every open ticket PR. `cw sync NNN`
  handles one.
- It handles only tickets at `pr`, `ci` or `ci-pass`, whose worktree has no
  uncommitted changes and whose session is not live. It skips the others and
  says why.
- For each PR that is behind `main`, in its worktree, it:
  1. merges `origin/main` (no rebase),
  2. resolves a conflict that touches only the version line by setting it to
     one patch above `main`,
  3. sets the version to one patch above `main`,
  4. runs `./check full`,
  5. pushes with no force.
- Any other conflict: it aborts the merge, leaves the branch as it was, sets
  `phase=blocked-sync`, and prints the conflicting files and the PR link.
- A failing `./check full`: it resets to the old tip, pushes nothing, sets
  `phase=blocked-sync` and prints the failure.
- A stacked ticket whose blocker has merged goes through `cw restack`, not a
  merge.
- A second run with nothing behind `main` changes nothing.
- `cw watch` notes the `origin/main` tip on each poll. When the tip moves, it
  runs `cw sync`.

### Auto-merge workflow
- A workflow, `.github/workflows/automerge.yml`, is added to this repo and to
  the templates for new repos.
- It runs on `pull_request` (`opened`, `reopened`, `synchronize`,
  `ready_for_review`, `labeled`, `unlabeled`) for `ticket/*` heads whose base is
  `main`.
- Arm job: when the PR has no `hold` label, it enables auto-merge with the
  merge-commit method, using `GITHUB_TOKEN`.
- Disarm job: when the PR has the `hold` label, it disables auto-merge.
- A PR whose base is not `main` is never armed.

### cw hold
- `cw hold NNN` adds the `hold` label to the ticket's open PR.
  `cw hold NNN --off` removes it.
- It creates the label when the repo lacks it.
- It changes only the label. The workflow does the arming and disarming.

### cw doctor
- New check: the repo allows auto-merge.
- New check: branch protection on `main` requires branches to be up to date
  and lists `spec-compliance`, `version` and `blockers`. In a repo with no
  `plugin.json`, `version` is not required.

### Merge method
- Merges stay merge commits.

### Phases
- New blocked phase: `blocked-sync`. `cw watch` shows it as NEEDS YOU, and
  shows a held PR as HOLD.
- Build skill step 8 no longer stops on `BEHIND`: `cw sync` handles it.
  `CONFLICTING` still stops.

### Docs
- `GLOSSARY.md`:
  - new entries: Spec compliance, Fingerprint, Sync, Hold;
  - Merger: the user merges docs and `fix/*` PRs, and the queue merges ticket
    PRs;
  - Phase and Blocked phase: add `ci`, `ci-pass`, `blocked-ci` and
    `blocked-sync`;
  - Sync (merge, no force) is separate from Restack (rebase, lease).
- `docs/design.md`:
  - the Merger row and step 7;
  - the line that says the `gh pr merge` deny rule keeps merging the user's
    job;
  - the branch-protection lines: up to date required, the three checks
    listed, auto-merge allowed.
- The build skill's last line changes from "review and merge the PR" to "the
  queue merges it; `cw hold NNN` stops it".

## Testing Decisions

- Test external behavior only: exit codes, printed lines, `gh` calls made,
  branch tips on the bare remote, and state-file phases. Do not test internal
  functions.
- Seams, highest first:
  1. `tests/e2e.sh stub` for the whole queue.
  2. The three check scripts, run directly in `tests/smoke.sh`.
  3. `cw sync` and `cw hold` against the stub `gh` and a bare remote in
     `tests/smoke.sh`.
- The stub `gh` in e2e grows:
  - labels, and adding and removing them;
  - the auto-merge arm and disarm state;
  - `mergeStateStatus`;
  - a merge step that merges an armed, green, up-to-date PR into the bare
    remote's `main` with a merge commit.
- The e2e stub stage proves:
  - two parallel tickets and one stacked ticket reach `pr`;
  - they merge in a valid order (the stacked one last);
  - each merge raises the version on `main`;
  - a PR with `hold` waits until `cw hold NNN --off`;
  - a PR whose reviewer says `spec: fail` stops at `blocked-review` after 1
    fix attempt and never merges.
- Smoke covers:
  - `spec-compliance`: pass on a match; fail on a missing line, a wrong
    fingerprint and a code change after the verdict; pass after a merge of
    `main` and after a version change.
  - `version`: fail on equal or lower; pass on higher; skip with no
    `plugin.json`.
  - `blockers`: fail on an open blocker; pass on a merged blocker and on no
    blocker.
  - `cw sync`: a clean merge; a version-only conflict resolved; a real
    conflict that leaves the branch as it was and sets `blocked-sync`; a
    stacked ticket sent to restack; a live session skipped; a second run is a
    no-op.
  - `cw hold`: adds the label, creates it when missing, `--off` removes it.
  - The settings lint: the new exclusions have their rtk twins.
- Prior art:
  - the `cw restack` and `cw pr` tests in `tests/smoke.sh` (stub `gh`, bare
    remote);
  - the e2e stub stage's stateful `gh` stub;
  - `check-version.sh` and its CI job.

## Out of Scope

- GitHub's native merge queue.
- Auto-merge for docs PRs and `fix/*` PRs.
- Squash or rebase merges.
- A GitHub App or PAT to make merges trigger workflows on `main`.
- Letting sessions merge, arm auto-merge or push to `main`.
- Spec compliance for tickets built before this spec.

## Further Notes

Known gap: a merge done by `GITHUB_TOKEN` does not trigger workflows on
`main`. `cw sync` runs locally from `cw watch`, so the queue still moves.

Trust boundary: no person now looks at a ticket PR before it merges. The
`spec-compliance` check proves only that the fingerprint matches. It does not
prove that a review ran. For Claude-built tickets, `cw` reads Codex's verdict
itself. For Codex-built tickets, the `reviewer` agent's verdict passes through
the Claude session, so a session could forge it. This is a known gap.

Filled in by the spec (the decisions did not say; veto any of them):
1. `cw sync` resolves a conflict confined to the version line by itself.
   Without this, the second of two parallel tickets blocks on every sync.
2. The workflow arms only PRs whose base is `main`. A stacked PR's base is
   `ticket/MMM`, which has no protection.
3. The fingerprint is taken against the Review base (the PR's base branch), so
   it stays the same through a restack. For PRs into `main`, this is the same
   as decision 3.
4. Tickets get a `Spec:` header line, because a ticket does not name its spec
   today.
5. In repos with no `plugin.json`, the version step and the `version` check
   skip, and `cw doctor` does not require that check.
6. The Stop-hook backstop accepts the version line change.
7. `cw` writes the verdict line, not the session.
8. Review gets its own counter of 2 fix attempts.
9. `cw sync` handles only tickets at `pr`, `ci` or `ci-pass`, with a clean
   worktree and no live session.
10. `cw hold` creates the `hold` label when it is missing.
11. Build skill step 8 stops only on `CONFLICTING`, not on `BEHIND`.
