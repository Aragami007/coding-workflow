---
name: build
description: Build one ticket end to end in its own worktree and open a PR. Typed as /code:build NNN.
disable-model-invocation: true
argument-hint: "NNN [--same-vendor-review]"
---
Build ticket NNN, the first word of `$ARGUMENTS` (file `docs/tickets/NNN-*.md`). Track progress with `${CLAUDE_PLUGIN_ROOT}/scripts/cw status set NNN phase=<step>` at each step.

0. **Worktree check.** Run `pwd`. It must contain `/.worktrees/ticket-NNN`. If not, stop and print: `cw start NNN`.
1. **Review base.** Run `cw status base NNN`. The commit it prints is the review base: derived from the merge-base with `main` (or the blocker's branch), so it is the same after a restart. Run `cw status set NNN phase=start`.
2. **Data shape.** Confirm it against the ticket; fix the ticket file if wrong. A new domain term gets a one-line entry in `GLOSSARY.md` in the same commit. `phase=shape`.
3. **Build** by the ticket's `Builder:`.
   - `claude`: load the `tdd` and `ponytail` skills. One failing test, then the code, at the ticket's seams (`phase=red`, then `phase=green`).
   - `codex`: run `/codex:rescue --background` with the brief = the ticket file plus "read ${CLAUDE_PLUGIN_ROOT}/skills/ponytail/SKILL.md first". Record the job ID with `cw status set NNN codex_job=<id>`. Only its terse report enters this context.
4. **Checks.** `./check fast` after each edit (the hook does it). `./check full` must pass (the Stop hook enforces it). `phase=checks`.
5. **Scope.** `git diff --name-only <base>` must sit inside `May edit` (plus the ticket file and `GLOSSARY.md`). Anything else goes back to the builder.
6. **Review with the other vendor.** `phase=review`. The advisor's check before completion is not this review. Step 6 is done only when the review output comes from the vendor that did not build.
   - Claude built: run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" review NNN` with a Bash timeout of 600000 ms. It calls the Codex companion outside the sandbox and prints the review verbatim. `/codex:review` cannot be called by a model (it is user-only), so never try it. Run it as its own Bash call, exactly as written.
   - Codex built: spawn the `reviewer` agent with the ticket path and the diff.
   - Review cannot run (quota, sandbox, error): run `cw status set NNN phase=blocked-review`, print the error and stop. The user decides.
   - Same-vendor review is allowed only when the user's own `$ARGUMENTS` contain `--same-vendor-review`. Then use the `reviewer` agent and add "Review was same-vendor (user override)" to Merge Danger. Never add this flag yourself.
   Both reviews also flag names that conflict with `GLOSSARY.md` or its *Avoid* lists. Fix correctness and naming findings only (`phase=fixing`).
7. **Commit and PR.** Commit with check evidence. Load the `pr` skill; the failing then passing test runs are Before and After. Sections: Summary, Evidence, Merge Danger. Write the body to `<state_dir>/NNN.pr.md` (the state dir is `<main checkout>/.git/coding-workflow/state/`; `cw status base` shows the checkout), then run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" pr NNN`. Run it as its own Bash call, exactly as written. Never run `gh` or `git push` directly. Never merge. `phase=pr`.

Reuse this worktree and branch for every later fix.

Next: review and merge the PR, then `cw next`.
