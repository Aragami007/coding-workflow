# 026: `cw restack` rebases a stacked ticket after its blocker merges
Blocked by: #022
Builder: claude
Effort: medium
Issue: #48

## Data shape
A **stacked ticket** has its branch `ticket/NNN` cut from its blocker's
branch, and its PR targets the blocker's branch. When the blocker's PR
merges into `main`, the stacked branch still holds the blocker's commits,
so it needs a **restack**: rebase `ticket/NNN` onto `origin/main`, drop the
blocker's commits, push, and point the PR at `main`. After 016 merged, 005
needed this by hand. The new subcommand is `cw restack NNN`. Its new Phase
is `blocked-rebase` (a Blocked phase).
Door: two-way for the branch (the old tip stays in the reflog and in the
command's output), one-way for the force push if the old tip is lost. Blast
radius: the one branch `ticket/NNN` and its PR.

## Delivers
`cw restack NNN`, in order:
1. Refuse (exit non-zero, change nothing) unless the ticket is stacked, its
   blocker's PR is merged, and the branch is `ticket/NNN`.
2. `git fetch origin`, then record the old tip, then rebase `ticket/NNN`
   onto `origin/main` so only the ticket's own commits remain.
3. Run `./check full`. On failure, stop with the output and leave the
   rebased branch unpushed; the old tip is printed so the user can reset.
4. Push with `--force-with-lease` to `ticket/NNN` only (never a ref named
   `main`; refuse any branch that is not `ticket/NNN`).
5. If the PR targets the blocker's branch, retarget it to `main`
   (`gh pr edit --base main`).
6. Print the old and new tip and the PR link. Set `phase` back to the
   phase it had, unchanged.

On a rebase conflict: `git rebase --abort`, leave the branch exactly as it
was, set `phase=blocked-rebase`, and print the conflicting files, the PR
link and the next step for the user.

Merge Danger and guards (confirm each by a test, change only what fails):
- `scripts/hook.py` `DENY` and the `deny` rules in `templates/settings.json`
  still block `gh pr merge` and any push naming `main`, and do not block
  `git push --force-with-lease origin ticket/NNN`.
- `restack` joins the canonical form: add it to `CW_CALL` and `CW_CANON` in
  `scripts/hook.py`, and add its `excludedCommands` entries (plain, quoted
  and `rtk` forms) to `templates/settings.json`, because it pushes.
- The PR body's Merge Danger names the branch rewrite when `cw restack`
  ran: `cw restack` appends one line to `NNN.pr.md` when it exists.
- `skills/build/SKILL.md` gets one line: a stacked ticket whose blocker
  merged runs `cw restack NNN` before `cw pr`. The CI watch's "main moved"
  stop stays as 022 wrote it.

Edge cases, one by one: blocker not merged; ticket not stacked; blocker
squash-merged (its commits differ from main's, so the rebase must use the
blocker's tip as the old base: `git rebase --onto origin/main <blocker tip>`);
branch already rebased (no-op, push skipped); lease rejected (someone
pushed): stop, print it, change nothing else; a dirty worktree: refuse.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/hook.py
- templates/settings.json
- skills/build/SKILL.md
- tests/smoke.sh
- tests/e2e.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/setup.py
- skills/tickets/, skills/to-spec/
- Any `deny` rule: no rule is removed or loosened.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first: clean
  restack of a squash-merged blocker; conflict leaves the branch untouched
  and sets `blocked-rebase`; failing `./check full` pushes nothing; the
  push targets only `ticket/NNN` with `--force-with-lease`; `hook.py` still
  denies `git push origin main` and `gh pr merge`, allows the restack push;
  the settings test still sees every deny rule.
- `bash tests/e2e.sh stub` covers a stacked ticket restacked after its
  blocker merges.
- `bash scripts/validate.sh` and `./check full` pass.
