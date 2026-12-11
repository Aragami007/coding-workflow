# 023: `cw issues` skips merged tickets and updates titles
Blocked by: none
Builder: claude
Builder note: Codex builder blocked by sandbox, see 023 session
Effort: low
Issue: #45

## Data shape
A **merged ticket** is a ticket whose `ticket/NNN` PR is merged (`gh pr list
--head ticket/NNN --state merged` covers squash merges) or whose state file
says `phase=merged`. A ticket file has a title line `# NNN: <title>` and an
optional `Issue: #<n>` line. The GitHub issue has a title `NNN: <title>`.
`cw issues` once created issues #19, #20 and #21 for merged tickets, and a
renamed ticket kept its old issue title.

## Delivers
- `cw issues` creates no issue for a merged ticket that has no `Issue:` line.
  Its output line is `NNN: skipped (merged)`.
- For a ticket with an `Issue:` line, it compares the issue title with
  `NNN: <title>` and edits the title only when they differ. Output:
  `NNN: retitled #<n>`. The body sync stays as it is.
- Rerunning `cw issues` right after a run creates nothing and changes
  nothing: every line reads `ok`, `skipped (merged)` or an unchanged result.
- A PR lookup that fails (no network, no gh) does not count as merged.
  The ticket is handled as not merged and the run does not crash.
- Edge cases, one by one: merged by squash; merged with its state file gone;
  state file `phase=merged` with no PR found; renamed ticket with an issue;
  renamed and merged ticket with an issue (title still updates).

## May edit
- scripts/cwlib.py
- tests/smoke.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/cw
- scripts/hook.py
- templates/settings.json

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first: a
  merged ticket gets no issue; a renamed ticket's title is edited once; a
  second run prints no `created` or `retitled`.
