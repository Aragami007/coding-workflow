# 041: `cw clean` keeps commits that the PR does not hold
Blocked by: none
Builder: claude
Effort: medium
Issue: #106
Timeout: 90
Budget: 10M
Spec: docs/specs/merge-queue.md

## Data shape
`cw clean` removes `.worktrees/ticket-NNN` and force-deletes the branch
`ticket/NNN` when the ticket's latest PR is merged (or closed, with `--closed`)
and the worktree has no uncommitted changes. It does not look at commits. A
commit made after the PR merged and not pushed is lost: only the reflog keeps
it. Found on ticket 039: the fix after PR #104 sat unpushed on a merged branch
(no commit was lost).

The PR's head commit (`headRefOid` from `gh pr list`) says what the PR holds.

## Delivers
`cw clean` removes a ticket only when both the tip of `ticket/NNN` and the
worktree's `HEAD` are the PR's head commit or an ancestor of it. The rule is the
same with `--closed`. Otherwise it prints
`keep ticket-NNN: commits not in PR #<n>` and leaves the worktree and branch.
A worktree whose `HEAD` is not on `ticket/NNN` is kept too, with
`keep ticket-NNN: HEAD is not on ticket/NNN`. A branch that another worktree has
checked out or is rebasing is kept after the removal.
Known limit: `cw clean` assumes that nothing else uses the ticket's worktree or
branch while it runs. A commit or checkout made during the run can be lost.
Edge cases:
- a second worktree in a paused rebase of the branch: keep the branch;
- a detached `HEAD` at the PR's head commit: keep;
- a second worktree on the branch: remove this one, keep the branch;
- a commit after the merge, not pushed: keep;
- a detached `HEAD` with a new commit: keep;
- the PR's head commit is not in the local repo: keep;
- the tip is the PR's head commit: remove, as now;
- the tip is behind the head commit (the head has a later commit, fetched):
  remove;
- a follow-up PR for the same branch is open: keep, as now.
The issue of a merged ticket is still closed, kept or not. The "Merged" row of
`docs/design.md` states the new rule.

## May edit
- scripts/cw
- scripts/cwlib.py
- tests/smoke.sh
- docs/design.md
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/hook.py, templates/settings.json.
- Any `deny` rule.
- `cw pr` and `cw sync`: no change in behaviour.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases with the `gh` stub, one per
  edge case in Delivers, plus `--closed` with an unpushed commit. Each "keep"
  case for an unpushed or unknown commit fails before the fix.
