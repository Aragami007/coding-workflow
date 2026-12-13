# coding-workflow

A Claude Code plugin (`code`) and its helper CLI (`cw`) that take a feature from questions to spec to tickets, build each ticket in its own worktree, and stop at an open PR. The merge queue merges a ticket PR that passes its gates; the user merges every other PR.

## Language

### Roles

**Driver**:
The Claude session that runs every step of a ticket and owns its files, hooks and final call.
_Avoid_: orchestrator, controller

**Builder**:
The vendor that writes a ticket's code, set per ticket by its `Builder:` line: `claude` or `codex`.
_Avoid_: implementer, coder

**Reviewer**:
The vendor that reviews a ticket's diff in a fresh context. By default the builder's own vendor: a headless Claude with the `reviewer` agent's rules for a Claude build, Codex for a Codex build. `cw review NNN --cross-vendor` picks the other one.
_Avoid_: checker, auditor

**Cross-vendor review**:
The review of a ticket's diff by the vendor that did not build it. Optional: only when the user asks, with `cw start NNN --cross-vendor-review` or `cw review NNN --cross-vendor`, because it spends the other vendor's quota.
_Avoid_: code review, peer review

**Advisor**:
The Opus model a Claude builder may consult during a ticket session (`--advisor opus`); never a reviewer.
_Avoid_: mentor, second opinion

**Merger**:
Whoever merges a PR into `main`. The queue (GitHub auto-merge, armed by the `automerge` workflow) merges `ticket/NNN` PRs into `main`; the user merges docs PRs and `fix/*` PRs. A session never merges.

### Tickets

**Spec**:
A feature's agreed requirements in `docs/specs/<feature>.md`, written by `/code:to-spec` and split into tickets.
_Avoid_: PRD, requirements doc

**Ticket**:
One buildable unit of a spec, a file `docs/tickets/NNN-<slug>.md` with the template sections, mirrored by a GitHub issue.
_Avoid_: task, story, job

**Ticket number**:
The three-digit `NNN` that names a ticket, its worktree `ticket-NNN`, its branch `ticket/NNN` and its state file.
_Avoid_: ticket ID, issue number

**Blocker**:
A ticket named in another ticket's `Blocked by:` line (one or more, `#001, #002`), which must be built first.
_Avoid_: dependency, parent

**Stacked ticket**:
A ticket started while one blocker's PR is still open, so its branch starts from that blocker's branch instead of `main`. A ticket stacks on one branch only: `cw start` refuses while two or more of its blockers are unmerged.
_Avoid_: chained ticket, child ticket

**May edit**:
The ticket section listing the only paths a build may change, plus the ticket file and `GLOSSARY.md`.
_Avoid_: allowlist, scope list

**Must not touch**:
The ticket section naming paths the build must leave alone; documentation for the builder, enforced through May edit.

**Check**:
The ticket section stating how the result is verified; distinct from `./check`, the repo's check command.

**Merge Danger**:
The PR section giving the change's door (one-way or two-way) and blast radius.
_Avoid_: risk section

### Bases

**Fresh base**:
The latest `origin/main` (or the blocker's branch) that `cw start` creates a ticket's branch from.
_Avoid_: start point, branch point

**Review base**:
The commit a ticket's diff is reviewed and scope-checked against: the merge-base of the ticket branch with `main` or the blocker's branch, so it survives a restart.
_Avoid_: start commit, diff base

**Fingerprint**:
A hash of a ticket's own diff against its Review base (three lines of context, no hunk numbers), without the top-level `version` of `.claude-plugin/plugin.json`. It stays the same through a merge of `main` away from the change, a version change and a restack, and changes with any change to the ticket's code, whitespace included, so it ties a Spec compliance verdict to one diff.
_Avoid_: hash, checksum, patch id

**Spec compliance**:
The reviewer's verdict that a ticket's diff does what its Delivers, May edit and Check, and its spec, say. It ends the review as one line, `spec: pass` or `spec: fail: <reasons>`; `cw review` records it with the fingerprint, and `cw pr` puts `Spec compliance: pass <fingerprint>` or `Spec compliance: fail: <reasons>` in the PR body. A fail goes to `fixing` and, after 1 fix attempt, to `blocked-review`.
_Avoid_: approval, sign-off

**Targeted re-review**:
Every `cw review` of a ticket after its first: it gets the previous review's findings and the diff since the last reviewed commit, and asks whether those findings are fixed and whether anything new broke in the changed lines. The spec verdict and the Fingerprint still cover the whole ticket diff. The first review, and one after a rebase, are full.
_Avoid_: incremental review, delta review

### Build

**Worktree**:
The ticket's own git worktree at `.worktrees/ticket-NNN`, which every edit happens in until the PR merges.
_Avoid_: sandbox, checkout

**Main checkout**:
The repo's primary working copy; no build edits it, and it holds the state dir.
_Avoid_: root repo, main worktree

**Phase**:
The step a ticket's build is at, recorded in its state file: `queued`, `start`, `shape`, `red`, `green`, `checks`, `review`, `fixing`, `blocked-build`, `blocked-review`, `pr`, `ci`, `ci-pass`, `blocked-ci`, `blocked-sync`, `blocked-timeout`, `blocked-budget`, `merged`.
_Avoid_: status, stage

**Stalled**:
How `cw status` shows a ticket whose session is gone and whose state has not changed for ten minutes before reaching `pr`; not a stored phase.

**Blocked phase**:
A phase named `blocked-<step>` where the build stopped on purpose and the user decides the next move (`blocked-build`, `blocked-review`, `blocked-ci`, `blocked-rebase`, `blocked-sync`, `blocked-timeout`, `blocked-budget`).
_Avoid_: failed, error state

**Notification**:
The one message per phase change that tells the user a ticket needs them (`pr` or a Blocked phase), on each set-up channel: ntfy, desktop (`notify-send`) and tmux (window `NNN!` with a bell).
_Avoid_: alert, ping

**Hold**:
The `hold` label on a ticket PR. While it is there, the `automerge` workflow keeps auto-merge disarmed, so the queue skips that PR. `cw hold NNN` adds it (and creates the label when the repo lacks it); `cw hold NNN --off` removes it. `cw watch` shows a held PR as HOLD.
_Avoid_: pause, block

**Merged ticket**:
A ticket whose `ticket/NNN` PR is merged (squash merges included) or whose state file says `phase=merged`; `cw issues` opens no issue for it.
_Avoid_: closed ticket, done ticket

**Restack**:
`cw restack NNN`: rebase a stacked ticket's branch onto `origin/main` after its blocker merges, push it with `--force-with-lease` to `ticket/NNN` only, and retarget its PR to `main`.
_Avoid_: re-stack, rebase script

**Sync**:
`cw sync [NNN]`: bring an open ticket PR that is behind `main` up to date. It merges `origin/main` into `ticket/NNN` (no rebase), sets the version and pushes with no force, leaving the checks to CI; on a real conflict it leaves the branch as it was and sets `blocked-sync`. It handles only tickets at `pr`, `ci` or `ci-pass` with a clean worktree and no live session; a stacked ticket whose blocker has merged goes to Restack instead. `cw watch` runs it when the `origin/main` tip moves. Sync merges and never rewrites history; Restack rebases and pushes with `--force-with-lease`.
_Avoid_: update branch, rebase

**Wave**:
The named tickets that are ready at one moment in `cw run`. A ticket is ready when `cw start` would accept it (at most one unmerged blocker) and that blocker has reached phase `pr` or later. `cw run --dry-run` prints the waves.
_Avoid_: batch, round

**Usage**:
A ticket's token counts (input, output, cache write, cache read) summed from its transcripts and kept in its state file; shown by `cw status` and `cw watch`.
_Avoid_: cost, spend

**Timeout**:
The `Timeout:` line of a ticket: the minutes a build session may run from `cw start`. Past it the hooks set the `blocked-timeout` phase, and `cw start NNN --extend <minutes>` gives that many minutes more.
_Avoid_: deadline, max runtime

**Budget**:
The `Budget:` line of a ticket: the tokens of Usage its build may reach. At it the hooks set the `blocked-budget` phase, and `cw start NNN --extend <tokens>` allows that many tokens more than are already used.
_Avoid_: token limit, quota, spend limit

### Retro

**Retro log**:
The file `docs/retro/YYYY-MM-DD.md` where a retro saves its findings, one file per day, each finding later marked as a ticket (`-> ticket NNN`) or `rejected: <reason>`.
_Avoid_: retro notes, post-mortem

### Guards

**Scope guard**:
The PreToolUse hook that refuses Claude's edits to files outside May edit as they happen.
_Avoid_: scope check, edit guard

**Backstop**:
The Stop hook's diff of every changed file against May edit, which catches Bash and Codex edits the scope guard cannot see.
_Avoid_: scope guard, post-check

**Read guard**:
The PreToolUse hook that refuses reads of lockfiles, dependency folders and large files without a range.

**Twin rule**:
A deny or exclusion rule repeated with an `rtk ` prefix so it still matches when rtk rewrites the command.

**Canonical form**:
The exact `python3 "<plugin>/scripts/cw" <subcommand>` call a session must use, so the sandbox exclusion matches the whole command.
_Avoid_: bare cw

**Placeholder file**:
An empty file the sandbox leaves at a protected path (`.mcp.json`, `.claude/agents` ...) in a worktree; the backstop ignores it.
_Avoid_: mount point, ghost file

### Tooling

**State dir**:
`<main checkout>/.git/coding-workflow/state/`, holding one JSON state file and an optional PR body (`NNN.pr.md`) and stop summary (`NNN.stop.md`) per ticket.

**Evidence bundle**:
The folder `cw diagnose NNN` writes under the state dir, `diagnose/NNN-<timestamp>/`, with a `README.md` index: what a person needs to understand a stuck ticket without re-running it. Token-like strings are masked in it.
_Avoid_: dump, report, log bundle

**Troubleshoot**:
`/code:troubleshoot NNN`: from the evidence bundle, prove one cause of a stuck ticket in a scratch fixture and fix it where it lives, stopping after 3 hypotheses that did not hold.
_Avoid_: debug session

**Sandbox probe**:
`cw doctor --sandbox`: one headless Claude session in a scratch repo that checks which commands leave the sandbox and which writes it refuses.

**Shim**:
`scripts/cw-shim`, installed as `~/.local/bin/cw`, which runs the newest installed plugin version's `cw`.
_Avoid_: wrapper, launcher

**Stub stage**:
`tests/e2e.sh stub`: the whole workflow on a fixture repo with fake claude, gh, Codex and uv; runs in CI.

**Real stage**:
`tests/e2e.sh real`: the same flow with a real headless Claude build and Codex review; run by the user before each release.
_Avoid_: live test, integration run
