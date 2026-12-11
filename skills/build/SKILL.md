---
name: build
description: Build one ticket end to end in its own worktree and open a PR. Typed as /code:build NNN.
disable-model-invocation: true
argument-hint: "NNN [--same-vendor-review]"
---
Build ticket NNN, the first word of `$ARGUMENTS` (file `docs/tickets/NNN-*.md`). Track progress with `${CLAUDE_PLUGIN_ROOT}/scripts/cw status set NNN phase=<step>` at each step.

0. **Worktree check.** Run `pwd`. It must contain `/.worktrees/ticket-NNN`. If not, stop and print: `cw start NNN`. If `$ARGUMENTS` contains `--resume-ci`, the PR is open and CI is running: skip to step 8.
1. **Review base.** Run `cw status base NNN`. The commit it prints is the review base: derived from the merge-base with `main` (or the blocker's branch), so it is the same after a restart. Run `cw status set NNN phase=start`.
2. **Data shape.** Confirm it against the ticket; fix the ticket file if wrong. A new domain term gets a one-line entry in `GLOSSARY.md` in the same commit. `phase=shape`.
3. **Build** by the ticket's `Builder:`.
   - `claude`: load the `tdd` and `ponytail` skills. One failing test, then the code, at the ticket's seams (`phase=red`, then `phase=green`).
   - `codex`: run `/codex:rescue --background` with the brief = the ticket file plus "read ${CLAUDE_PLUGIN_ROOT}/skills/ponytail/SKILL.md first". Record the job ID with `cw status set NNN codex_job=<id>`. Only its terse report enters this context.
4. **Checks.** `./check fast` after each edit (the hook does it). `./check full` must pass (the Stop hook enforces it). `phase=checks`.
5. **Scope.** `git diff --name-only <base>` must sit inside `May edit` (plus the ticket file and `GLOSSARY.md`). Anything else goes back to the builder.
6. **Review with the other vendor.** `phase=review`. The advisor's check before completion is not this review. Step 6 is done only when the review output comes from the vendor that did not build. Commit your work first: the review command refuses uncommitted files, because its spec compliance verdict covers the committed diff.
   - Run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" review NNN` with a Bash timeout of 600000 ms. It reads the builder from the ticket state and calls the other vendor outside the sandbox: Codex for a Claude build, a read-only headless Claude (the `reviewer` agent's rules) for a Codex build. It prints the review verbatim. Run it as its own Bash call, exactly as written. Never review in this session instead, and never call `/codex:review` (user-only).
   - Spec compliance: the review also checks the diff against the ticket and its spec, and ends with a line `spec: pass` or `spec: fail: <reasons>`. The review command reads that line from the other vendor itself and records it, for a Claude build and a Codex build alike. Never record or write the line yourself, and never run it with `--verdict`. It refuses to record when the branch moved during the review: commit nothing while it runs. It prints `cw: spec compliance: pass <fingerprint>` or `fail: <reasons>`. On a fail the phase is `fixing`: fix what the reasons say, commit, and run step 6 again. The review has its own counter of 2 fix attempts, apart from the CI one. When `cw status NNN` shows `phase=blocked-review` after the third failing diff, stop and print the reasons. Never write the `Spec compliance:` line in the PR body: the PR command writes it, and a fail verdict puts its fail line into an open PR at once. `cw status set` refuses every `spec_*` key.
   - Review cannot run (quota, sandbox, error): run `cw status set NNN phase=blocked-review`, print the error and stop. The user decides.
   - Same-vendor review is allowed only when the user's own `$ARGUMENTS` contain `--same-vendor-review`. Then run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" review NNN --same-vendor-review` and add "Review was same-vendor (user override)" to Merge Danger. Never add this flag yourself.
   Both reviews also flag names that conflict with `GLOSSARY.md` or its *Avoid* lists. Fix correctness, naming and spec compliance findings only (`phase=fixing`); commit each fix before the next review.
7. **Commit and PR.** Commit with check evidence (step 6 already needs the commit; a code change after the review makes the PR command refuse: the review is stale, run step 6 again). Load the `pr` skill; the failing then passing test runs are Before and After. Sections: Summary, Evidence, Merge Danger. Write the body to `<state_dir>/NNN.pr.md` (the state dir is `<main checkout>/.git/coding-workflow/state/`; `cw status base` shows the checkout), then run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" pr NNN`. It sets the plugin version (one patch above `origin/main`) and commits only that; never bump it yourself. Run it as its own Bash call, exactly as written. Never run `gh` or `git push` directly (step 8 names the only exceptions). Never merge. A stacked ticket whose blocker has merged runs `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" restack NNN` (own Bash call, exactly as written) before the `pr` call. If restack fails, stop and print its output: do not run `pr`. `phase=pr`.
8. **CI.** `phase=ci`. Run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" ci NNN` with a Bash timeout of 600000 ms, as its own Bash call, exactly as written. It waits up to 9 minutes and prints one word:
   - `pass`: `phase=ci-pass`. Done. If stderr says the PR has no checks, say so in your report.
   - `pending`: run it again. Stop with `phase=blocked-ci` when stderr says the total wait is used up, or when stderr says the PR head is not your tip and the step 7 push command did not fix it.
   - `fail`: run the same command with `--log` added (own Bash call). It prints the failed job's error lines under `== run <id>: <job>`. If it exits 1, the log cannot be read: stop (below). If the phase is `blocked-ci` (`cw ci` set it after 2 failed fix attempts), stop with this log. Otherwise:
     1. Run `./check full`. If it passes and `cw status NNN` shows no `ci_rerun` line, the job may be flaky. Check the base (below), run `cw status set NNN ci_rerun=wait`, run `gh run rerun <id> --failed` (the only `gh` write you may run yourself), then step 8 again.
     2. Otherwise check the base (below), reproduce the failure, fix it inside `May edit` (`phase=fixing`) and commit with the check evidence.
     3. Before the push: every fix gets step 6 again, a test-only fix too (any committed change makes the review stale, and the PR command refuses a stale review). A test-only fix also gets the line `CI fix: <one line>` added to `<state_dir>/NNN.pr.md`.
     4. Run the step 7 push command (it pushes, updates the PR body and adds no second PR), then step 8 again.
   - Check the base: run `gh pr view <PR number> --json mergeable,mergeStateStatus` (read only). `CONFLICTING` or `BEHIND` means main moved under the PR: stop.
   - To stop, run `cw status set NNN phase=blocked-ci`, then print: the failing check, its error lines, what you tried, the PR link and one suggested next step. Stop after 2 failed fix attempts, when the log cannot be read, when the fix needs edits outside `May edit`, or when main moved.

Reuse this worktree and branch for every later fix.

Next: review and merge the PR, then `cw next`. Reopening the ticket with `cw start NNN` while the phase is `ci` resumes at step 8.
