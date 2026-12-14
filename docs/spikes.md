# Phase 0 spikes

Status at 0.2.0: Q1, Q2, Q4 and Q6 answered; Q3 closed as not needed; Q5 deferred (not tested). Findings from the live runs are below the table; release evidence is in the last section.

| # | Question | Assumption built in | Command to verify | Status |
| --- | --- | --- | --- | --- |
| 1 | Can a skill trigger `/codex:review` and `/codex:rescue`, or must it spawn `codex:codex-rescue`? | `build` writes the slash commands | run `/code:build` on a toy ticket | answered: `/codex:review` is user-only (`disable-model-invocation`); a model cannot call it. `build` runs `cw review NNN`, which calls the companion script outside the sandbox. `/codex:rescue` is model-callable through the `codex:codex-rescue` agent |
| 2 | Does Codex edit inside the calling session's worktree? | yes (cwd inherited) | `git -C .worktrees/ticket-N status` after a `rescue` | answered: yes. Codex built 015 in its worktree; the diff held only `scripts/cwlib.py`, `tests/smoke.sh` and `plugin.json` (PR #26) |
| 3 | Can a script read Codex job state without Claude? | not used; `cw` stores `codex_job` only | `codex --help` | closed, not needed: no script reads job state. Recording the job id (`codex_job`) is unverified: the 015 build never recorded one, and it still reached a PR |
| 4 | Hook input fields | `cwd`, `tool_input.file_path`, `tool_input.command` | add `cat > /tmp/hook.json` as a hook | answered for PreToolUse (probe hook, claude 2.1.341): `cwd`, `tool_name`, `tool_input`, `tool_use_id`, `transcript_path`, `session_id`, `permission_mode`, `effort`. PostToolUse not captured: the probe command was blocked |
| 5 | Plugin hooks coexist with the Codex plugin's Stop hook | yes | install both, end a turn | deferred, not tested. No hook conflict was reported in the 015, 016 or 005 runs, but nobody checked for one |
| 6 | `/sandbox` confines Codex to the worktree but allows OpenAI and `~/.codex` | untested | see `/sandbox` | answered: Codex needs `excludedCommands` (`cw review` runs outside the sandbox); `allowWrite` cannot open `~/.claude/plugins/data`. `~/.codex`, the uv cache and OpenAI domains are allowed (0.1.2, 0.1.3, 011 run) |

## Findings from the first live run (toy repo, `/code:build 001`, headless)

- Hooks load and run in a real session: claim, file list, `check: pass`, phases and ruff on edit all reached the state file. Q4 answered: `cwd` and `tool_input.file_path` are present.
- `Read(./.venv/**)` and lockfile deny rules also block `uv` inside the sandbox. Removed from the template (the read-guard hook covers Claude's own reads). Fixed in 0.1.1.
- A fresh worktree has no `.venv`; `cw start` now runs `uv sync` outside the sandbox. Fixed in 0.1.1.
- **Q6, partly answered (0.1.2):** the sandbox blocked writes to `~/.codex` (Codex review never ran), writes to uv's cache, and the SSH key (`git push`). The template needs a sandbox allowlist for these; the settings schema for it has not been checked.
- The Codex review step fell back to the `reviewer` agent, so it was not cross-vendor. Cross-vendor review is unproven until the sandbox allows `~/.codex`.
- Not run: Codex as builder, `gh pr create`, `cw clean`, `cw watch` live.

- 0.1.2 adds a sandbox allowlist (`~/.codex`, `~/.cache/uv`, OpenAI/GitHub/PyPI domains; `git push` and `gh` run outside the sandbox). A headless probe in the toy worktree could write both dirs and reach chatgpt.com (HTTP 200). Still unproven: an actual `/codex:review` run and a real `git push`.

- 0.1.3: `/codex:review --base <start>` ran headless in the toy worktree and returned findings (cross-vendor review works). It needs `node *codex-companion.mjs*` in `excludedCommands`: the plugin writes job state under `~/.claude/plugins/data`, which `allowWrite` could not open. The Bash trim hook now skips commands matching `excludedCommands`, because its `( cmd )` wrapper hid them from the matcher.
- Codex's review also caught two template problems (broad `gh *` exclusion, `git push*main*` deny glob matching `maintenance`), both fixed in 0.1.3, and a toy-code bug (`"hello—world"` -> `helloworld`).
- Still unproven: a real `git push`, `gh pr create`, Codex as builder.

- 0.1.4 (retro tickets A to D): Stop hook diffs every changed file against May edit (Bash and Codex edits included); trim hook prints `[exit rc]`; build stops with `phase=blocked-review` unless the user types `--same-vendor-review`; CI, pre-push and AGENTS.md added. `setup.py` now installs the skeleton `.gitignore` entries and runs `uv lock` so a first ticket never creates `uv.lock`.
- Budget (measured by script, not `/context`): the 6 always-loaded `code` descriptions total about 950 characters. `ponytail` is the longest at 366. Standalone `mattpocock-skills` and `ponytail` plugins are also installed on this machine, so the same 6 descriptions load twice.

## Advisor calls in a transcript (ticket F)

Found by running `claude --model sonnet --advisor opus -p "Call the advisor tool once..."` (claude 2.1.341) and reading `~/.claude/projects/<cwd>/<session>.jsonl`.

Matching rule: a line with `"type": "assistant"` whose `message.content` holds a block with `"type": "server_tool_use"` and `"name": "advisor"`. Count distinct block `id`s. Do not match on the word `advisor` alone: tool declarations (`"type": "advisor_20260301"`, in `api-request-blob` lines) and `tool_reference` entries also contain it, and the `advisor_tool_result` block is the reply, not a call.

Sample line (other keys trimmed):

```jsonl
{"type":"assistant","message":{"id":"msg_011ChtAyAAmXTJCJEDzeZngK","role":"assistant","content":[{"type":"server_tool_use","id":"srvtoolu_01S7M36bp48FZVBF6d1HVNJG","name":"advisor","input":{},"caller":{"type":"direct"}}]}}
```

`claude --help` does not list `--advisor`, but the flag is accepted (the test session above ran and called the advisor).

## Strict sandbox and rtk-safe rules (ticket 008)

- Strict sandbox key: `sandbox.allowUnsandboxedCommands: false` (the `/sandbox` Overrides tab calls it "Strict sandbox mode"). Source: code.claude.com/docs/en/sandboxing. With it off, Claude ignores `dangerouslyDisableSandbox`, so a failed command is not retried outside the sandbox. `excludedCommands` still run outside the sandbox. The default value is not stated on that page; not confirmed.
- Caveat: if the key is set to `false` in managed settings or `--settings`, the sandbox becomes admin-required and Claude Code ignores repo files that loosen it, including `excludedCommands` in `.claude/settings.json`. Then every `git push`, `gh` and `cw pr|review|issues` exclusion stops working. Set the key in project settings only, or add the exclusions to the same managed file.
- `rtk` rewrites commands to `rtk <cmd>`, and permission rules match the rewritten text, so every deny rule and exclusion has an `rtk` twin (smoke lints this). The pre-bash deny also accepts `rtk proxy`.
- Exclusions match the whole Bash text. The build skill quotes the script path (`python3 "<root>/scripts/cw" pr NNN`). The template lists both forms (`python3 */scripts/cw pr *` and `python3 "*/scripts/cw" pr *`, each with an rtk twin), and the hook compares with and without the quotes, so either way of matching works. Strict mode gives no retry, so a miss would make `cw pr` fail inside the sandbox; the first live run must confirm it.
- `setup.py` merges the template with `setdefault`, so an existing repo keeps its own `allowUnsandboxedCommands` value and gets the key only when it has none.
- Strict mode also removes the retry for sandboxed writes that used to pass only after it. The first live run must confirm that, from a ticket worktree, `cw status set` still writes under `<main>/.git/coding-workflow/state/` and `git commit` still works.

## Live run of ticket 011: strict mode, exclusions, ENOENT (ticket 012)

- Strict mode (`allowUnsandboxedCommands: false`) still allows writes to `<main>/.git/coding-workflow/state/` and `git commit` from a ticket worktree. Confirmed in the 011 run (`cw status set` and commits worked).
- Exclusions match the whole command text. A compound command such as `CW=x; python3 "$CW" review 011` or `git commit -m a && python3 ".../scripts/cw" pr 011` matches no exclusion, so it runs sandboxed. Strict mode gives no retry, so it fails. Fix (012): the pre-bash hook blocks any non-canonical `cw pr|review|issues` call and prints the exact command to run on its own; canonical calls pass unwrapped.
- ENOENT evidence from 011: `cw review 011` run inside the sandbox ended with `ENOENT: no such file or directory, mkdir '/home/kausthuba-belagod/.claude/plugins/data/codex-openai-codex/state/ticket-011-92e8fc23931059fa/jobs'` (log `011.toolu_01SyqT7SyBZtWxz9bdBA1S6G.log` in the state dir). The Codex companion could not create its job directory because the sandbox does not allow writes there. This is the same limit as Q6 and the reason `cw review` must run outside the sandbox.
- `cw start` could base a worktree on a stale local `main`, and a piped `| tail` hid the exit code. Fixed in 012: fetch and fast-forward first, refuse a diverged `main` or a ticket missing on the base, and block a last-stage `| tail` or `| head`.
- `./check full` reached api.anthropic.com and datadoghq.com through the `claude` CLI (`claude plugin validate` in pre-push, `claude plugin list` in `setup.py`). Both are skipped now: pre-push no longer calls `claude` (ticket 014); smoke puts a failing stub `claude` first on PATH.

## `claude plugin validate` and CLAUDE.md at the root (ticket 013)

- `claude plugin validate . --strict` warns "CLAUDE.md at the plugin root is not loaded as project context". This repo is plugin and project, so it keeps `CLAUDE.md` (`@AGENTS.md`) at the root.
- `validate --help` lists `--json`, `--profile` and `--strict` only. No flag, manifest key or ignore file accepts one warning. Checked 2026-12-11.
- Fix (option 2): `validate --strict --json` runs (since 014, as `scripts/validate.sh` in CI, not in pre-push) and accepts exactly one warning (path `root`, message starting with the CLAUDE.md text). Any other warning, any error, a `failure` value or non-JSON output fails the push. Smoke covers each case with a stub `claude`.
- Inside the Claude sandbox `validate` also warns `.mcp.json` is not a regular file (a sandbox placeholder), so a full pass needs a normal shell.

## Gates in CI, and the newest plugin (ticket 014)

- Push-time checks ran inside the agent's sandbox and gave different results there (`.mcp.json` placeholder warning, blocked network). pre-push now runs `scripts/check-version.sh` only. The `validate` job in `.github/workflows/check.yml` installs the Claude Code CLI with npm and runs `scripts/validate.sh`, with `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`. `CW_NO_VALIDATE` is gone.
- `cw-shim` replaces the symlink to a versioned folder. Install it as a copy (`install -m755`); it picks the newest installed version (release above rc, `rc10` above `rc9`) at run time. `CW_PLUGIN_CACHE` overrides the cache folder for tests.
- `cw doctor` checks the running version, the shim, the Codex plugin, `gh auth status` and that `main` has required checks. Run it outside the sandbox. `cw next` points to it when cw is older than the newest installed version.
- Not verified locally: the CI `validate` job and `npm install -g @anthropic-ai/claude-code` on the runner. The first PR run shows whether they work.

## `cw pr` from a ticket session: gh 401 and locked .git/config

- Symptom (014 run): `cw pr 014` pushed, then `gh pr create` failed with HTTP 401, and `git push -u` could not set the upstream because `.git/config` was locked.
- Cause: the call ran inside the sandbox. The sandbox write-protects `.git/config` and `.git/hooks` in every worktree (sandboxing docs), and it keeps gh's token file `~/.config/gh/hosts.yml` readable but not the system keyring. gh stored its token in the keyring, so inside the sandbox it had none. The same 401 made `pr_of` fail, so `cw status base` treated a merged blocker as unmerged.
- Fix: gh's token lives in a file (`gh auth login --insecure-storage`, once per machine), so gh works inside the sandbox and `cw pr` no longer depends on `excludedCommands` matching. `cw pr`, `cw pr --docs` and `cw issues` check `gh auth status` first and print that command when it fails, before pushing anything. Pushes use `git push origin <branch>:<branch>` (no `-u`, no `.git/config` write). `base_branch` reads "blocker merged" from git (blocker tip is in `origin/main` or `main`), so it is right without gh; gh only covers squash merges. `cw doctor` fails when the token is keyring-only.
- `cw review` still needs the exclusion: the Codex companion writes under `~/.claude/plugins/data`, which the sandbox cannot open.

## Sandbox mount-point files trip the scope backstop (ticket 005 run)

- Long sandboxed commands left empty files in the worktree for paths the sandbox protects: `.claude/agents`, `.claude/commands`, `.claude/hooks`, `.claude/launch.json`, `.claude/loop.md`, `.mcp.json`. The Stop hook listed them as changes outside May edit.
- Fix (0.2.0-rc8): the backstop ignores an untracked file when it is empty and its path has a dot component. A non-empty file there, or an empty file outside dot folders, still blocks.

## `e2e real` hung, then stopped at phase=green (0.2.0-rc9)

- Symptom: `bash tests/e2e.sh real` ran 30+ min, then printed `phase=pr (got: queued)`, no commits, no PR, `cost: n/a`. The terminal showed nothing during the run. `claude.json` and `claude.err` stayed at 0 bytes, but their mtime kept changing.
- Root cause 1 (test harness): the real stage put a `claude` wrapper first on PATH and exec'd `$(command -v claude)`. On this machine that is the omarchy dispatcher (`~/.local/state/omarchy/agent-accounts/bin/claude` → `omarchy-agent-account-exec`). The dispatcher looks `claude` up on PATH again and skips only its own folder. It found the wrapper, and the wrapper exec'd the dispatcher again, in an endless loop. Each pass added the wrapper's flags again and re-truncated both files. Evidence: `ps` showed one `/bin/sh $T/bin/claude` at 94% CPU, with `-p --plugin-dir … --output-format json` repeated hundreds of times. It hung first in step 1 (`setup.py` → `claude plugin list`), which is why nothing was printed. After that process was killed, it hung again under `cw start`. The loop probably ended only when the argument list hit ARG_MAX. A scratchpad probe (a fake PATH dispatcher, the old wrapper, `timeout 20`) reproduced it: exit 124, args 3.4 KB → 10 KB in 4 s.
- Fix 1 (`tests/e2e.sh`): the wrapper is in `$T/cbin`, on PATH only for `cw start 001`. It resets PATH to a value without `$T/cbin` before exec, so the dispatcher finds the real CLI and the `$T/bin` stubs stay. It refuses re-entry (`CW_E2E_WRAPPED`, exit 97). `setup.py`'s `claude plugin list` no longer goes through the `-p` wrapper. The wrapper streams events (`stream-json --verbose`), and the summary reads the last `result` event. Ctrl-C keeps the fixture. Interactive `cw start` is not affected: only the test puts a `claude` shim ahead of the dispatcher.
- Ruled out by a 2-minute probe with the exact flags (`-p --plugin-dir … --permission-mode bypassPermissions --output-format stream-json --verbose --model sonnet --effort low --advisor opus`): every flag is accepted. The init event lists `code` once, from the checkout (`code@inline`), so the installed plugin does not clash.
- Root cause 2 (plugin): with the loop gone, claude built ticket 001 (tests green). Then `./check full` failed with `I001` and `FURB167` in `.code/lint-tickets.py`. ruff 0.17 enables those rules by default, and the skeleton's `ruff check .` also linted the plugin's own linter that `setup.py` copies in. Every new repo failed `./check full` before its first ticket, and interactive builds hit the same failure. The build stopped at `phase=green, check=fail`, and the Stop hook repeated the failure each turn.
- Fix 2 (0.2.0-rc9): the skeleton `pyproject.toml` sets `extend-exclude = [".code"]`, and `scripts/lint-tickets.py` passes the new defaults. `setup.py` never overwrites files, so a repo set up earlier keeps its old copy: delete `.code/lint-tickets.py` and run `setup.py --refresh`. smoke.sh checks the exclude.
- Evidence: after both fixes, `bash tests/e2e.sh real` passed on the first try (7 ok, 0 FAIL, `cost: $0.215`). Before fix 2, the same run reached `phase=green, check=fail` (23 turns, `cost: $0.229`).

## Release 0.2.0 evidence (ticket 017)

Each "Done when" item in [docs/specs/0.2.0.md](specs/0.2.0.md), with its evidence. PRs are in `Aragami007/coding-workflow`.

1. **Claude-built ticket, open PR, Codex review.** 016 (PR #27) and 005 (PR #28) were built by Claude. Both PRs record the Codex review run by `cw review` outside the sandbox. #28: "Cross-vendor review (Codex): 7 findings, all in the test script, all fixed". #27: "Codex review fixed: doctor names the checkout to refresh...". Not fully hands-off: the 005 run exposed the sandbox mount-point files (fixed in rc8, section above) and the 011 run exposed the `cw` exclusion matching (fixed in 012).
2. **Codex-built ticket, reviewed by the `reviewer` agent.** 015 (PR #26): "Built by Codex, reviewed by Claude (`reviewer` agent). Review found a missing-on-base gap, a fixture that hid it, and an unchecked `git show` return code. All three are fixed." Scope: the diff touched only the three files in May edit.
3. **Parallel and stacked, merged cleanly.** 015 (PR #26, opened 09:38:26Z) and 016 (PR #27, opened 09:38:54Z) were built in parallel; 005 (PR #28) was stacked on 016 and started before 016 merged. Merges on 2026-12-11: #26 at 09:39:20Z, #27 at 09:50:12Z, #28 at 10:01:04Z. Each PR targets `main`; all three merged without conflicts. Manual steps: 005 was rebased onto `origin/main` after 016 merged, and its PR was force-pushed by the user at Claude's request, so updating a stacked PR still needs a person.
4. **`tests/e2e.sh`.** The stub stage runs in CI (PR #28; its output is in that PR). The real stage was run by the user outside the sandbox on 0.2.0-rc9, output from `~/e2e-real-0.2.0.txt`:

```text
ok   setup.py textstats sets up a new repo
ok   setup.py --refresh is a no-op
ok   spec and tickets pass the ticket lint
ok   state reaches phase=pr
ok   state has check=pass
ok   commit touches only May edit files
ok   one PR created
cost: $0.15265850000000003
e2e real: pass
```

   The run found two bugs, both fixed in rc9 (section "`e2e real` hung" above): the PATH dispatcher loop in the test, and ruff 0.17 failing new repos.

### Stacked base and `cw` commands

- Stacked base: 015 fixed reading the blocker from origin/main when the ticket file is missing locally. Before: `FAIL late stacked base (rc=0): Preparing worktree (new branch 'ticket/002')`. After: `ok   cw start stacks a ticket missing from local main on ticket/001` (PR #26).
- `cw review` and `cw pr` ran with no manual step on 005 (PR #28); `cw pr` opened each PR. The stub e2e covers both: push without `-u`, one PR after two runs.

### `/usage` per ticket

Met by ticket 024. `cw status` and `cw watch` sum the four `usage` counts (input, output, cache write, cache read) over the ticket's transcripts, count each message id once, and store the result as `usage` in the state file. The `tok` column shows the sum (`1.2M`, `340k`), `-` without a transcript. Cost is out of scope: transcripts hold no cost field. Sandbox check: a real `cw` call from a ticket session read `~/.claude/projects/<ticket project>/*.jsonl` without a sandbox exclusion (sample: 24 input, 5504 output, 53768 cache write, 740773 cache read = 800k). Earlier tickets (015, 016, 005) were not recorded; their usage is not recoverable. Earlier e2e real run costs: $0.229, $0.215, $0.153.

## Commits authored as `t <t@t>` (0.2.9)

- Symptom: about 50 commits on `main`, from `b2f2a31` through ticket 024, are authored `t <t@t>`. `git config --show-origin --get-all user.email` in the main checkout listed `file:.git/config t@t` after the two global entries.
- Root cause: smoke fixtures set `user.email t@t` with a local `git config`. Before the `GIT_*` unset and the 0.2.8 temp-dir guard, a fixture ran against the real repo and wrote that into its `.git/config`. Worktrees share that file, so every ticket session committed as `t`.
- Fix: unset the local `user.email` and `user.name`. `cw doctor` now fails when the checkout's local `user.email` differs from the global one, and names the unset commands. `.mailmap` maps `t <t@t>` to the real identity for `git log` and `git shortlog`; GitHub's web views ignore it. History is not rewritten.

## Several blockers: only the first counted (0.2.12)

- Symptom (found while designing the merge queue): `lint-tickets.py` accepts `Blocked by: #001, #002`, but `cwlib.blocker_of` read only the first number. With 001 merged and 002 open, `cw start` based the ticket on `main` and missed 002's code; with both open it stacked on 001 alone. `cw restack` also followed only the first blocker.
- Fix: `blockers_of` reads every number. `base_branch` stacks on the one unmerged blocker, returns `main` when none is unmerged, and raises `NoBase` (naming them) when two or more are, so `cw start` refuses before creating a branch. `cw restack` with several blockers follows the one whose branch the PR targets, and refuses otherwise. Smoke: five new cases, each failing before the fix.

## A Codex-built ticket reviewed by Codex (031, 0.2.14)

- Symptom: ticket 031 (`Builder: codex`) reported "Codex built it" and then "cw review ran the review with Codex". PR #72 carried only Codex review notes.
- Root cause: the review had two doors. `cw review` always called Codex; for a Codex build, build step 6 asked the session to spawn the `reviewer` agent instead. The session took the wrong door and nothing stopped it.
- Fix: one door. `cw review NNN` reads the builder from the ticket state and calls the other vendor: the Codex companion for a Claude build, a headless read-only Claude (`claude -p`, the `reviewer` agent's rules and model, tools Read/Grep/Glob, the worktree through `--add-dir`) for a Codex build. The Claude review runs from a scratch folder so the ticket hooks stay out, and without `CLAUDECODE` so it is not refused as a nested session. `--same-vendor-review` (user override only) picks the builder's vendor. Build step 6 is one command for both builders. Smoke: 9 cases, 8 failing before the fix. A live Claude review was not run here (no sign-in in the cloud workspace); the CLI accepted every flag.

## Spec compliance: what the reviews left open (030, 032, 040; 0.2.18)

- Known limit (030): an edit moved between two blocks of one file with identical 3-line context keeps its fingerprint. Fixing it fights the rule that merging `main` keeps a verdict; accepted.
- Codex quota (030, 032): each review ran Codex twice and up to three reviews per ticket, so one hard ticket used a 5-hour Codex window. 040 made it one call per review, targeted re-reviews and one automatic fix round. The companion (1.0.6) takes no reasoning-effort option for reviews, so that lever does not exist.
- 032 and 040 were reviewed same-vendor (user override, Codex quota). 032's PR lists its open points; the one that mattered before auto-merge (sync running ticket code outside the sandbox) is fixed in 0.2.19, below.

## cw sync and cw restack ran ticket code outside the sandbox (0.2.19)

- Found in 032's review: `cw watch` runs `cw sync` outside the sandbox with the user's credentials, and sync ran the ticket's own `./check full` before pushing. `cw restack` (an excluded command, so also outside the sandbox) did the same. A ticket that changed a test or check script would run that code unsandboxed on the user's machine, which matters once auto-merge lets sessions run unattended.
- Fix: neither runs `./check`. They push the merge or rebase; the push reruns the required CI checks, and branch protection's "require branches to be up to date" holds the merge until they pass. The ticket session's own checks still run inside the sandbox, as before. Smoke: the failing-check and unstartable-check cases now expect a push and no check run; they failed before the fix.

## Auto-merged PRs leave their issue open (033, 0.2.21)

- Symptom: ticket 033's PR (#95) armed itself and was merged by `github-actions[bot]`; its body says `Closes #70`, but #70 stayed open (its timeline shows the cross-reference and no close).
- Cause: a merge GitHub makes through auto-merge armed with the workflow's `GITHUB_TOKEN` does not run the closing keywords, the same limit that stops it from triggering workflows on `main`.
- Fix: `cw issues` closes the open issue of every merged ticket (with a comment), once; `cw clean` does the same for the tickets it cleans. Smoke: a merged ticket's issue is closed and an unmerged one's stays open; a rerun closes nothing; the first case failed before the fix.

## setup.py --refresh duplicated the gates in the plugin's own repo (0.2.23)

- Symptom: the settings refresh after 033 (PR #98) also added `.github/workflows/gates.yml` and four `.code/` gate scripts to this repo. Its `gates` jobs ran the scripts from `main`'s `.code/`, which did not exist yet, so the required `version` and `blockers` checks failed, and with admins included nobody could merge.
- Cause: the plugin repo already runs the same three gates from `main`'s `scripts/` in `ci.yml`; setup treated it like a project repo. A `.code/` copy here would also go stale whenever `scripts/` changes, and a stale `.code/cwlib.py` would compute different fingerprints from `cw`.
- Fix: in the plugin's own repo (`.claude-plugin/plugin.json` and `scripts/check-version.sh` present), setup installs no `gates.yml` and copies only `lint-tickets.py` to `.code/`. Smoke: refresh in an archive of this repo adds neither; it failed before the fix.

## cw run started every ticket at once; Codex review by default (0.2.32)

- Symptom: `cw run` on 034–039 started all six tickets in the first pass, ignored `--max` and reported them as merged. Separately, 034's `cw sync` was blocked with "Staged '.claude-plugin/plugin.json' using previous resolution", 035's worktree sat in a half-done merge that made `cw review` and `cw pr` cover the old commit, and a Codex build still running after 8 minutes was cancelled.
- Cause: a blocker counted as merged when its branch tip was an ancestor of main. A just-started branch points at a main commit, so every fresh ticket looked merged: its dependents became ready and it stopped counting toward `--max`. The rerere block came from the user's global `rerere.enabled`, which replayed an earlier version-line resolution and staged it. A real tmux run also showed that `new-window -t <session>` targets the current window's index, so from inside the session (the loop's own window) every new window failed with "index in use"; the stub tmux had hidden it.
- Fix: a tip counts as merged only when a merge brought it into main, not when it sits on main's first-parent line; gh still covers squash, rebase and fast-forward merges. `cw sync` and `cw restack` run git with `rerere.enabled=false`. `cw review` and `cw pr` stop on a merge in progress, with the way out. `cw codex` exits 3 when Codex is still working and waits on the same job when called again; only a job past its cap is cancelled. `cw run` targets `<session>:`, runs its loop in window `cw-run` and attaches you from a plain terminal, uses your session inside tmux, keeps a failed `cw start` on screen (marked `NNN!`, slot freed) and refuses a second loop for the same repo. Reviews are same-vendor by default; Codex reviews only with `--cross-vendor-review`, and `cw doctor` lists the Codex plugin as optional. Checked in real tmux 3.4 with a fake `claude`: waves, `--max`, the stacked start at `pr`, attach and detach, the in-session path and a failed start.

## cw run end to end: tests/sim-run.sh (0.2.36)

- Harness: `bash tests/sim-run.sh` runs `cw run` from a pty with real tmux (private socket) and real git (a bare repo as GitHub), the real `cw` and hooks, a fake `gh` (`tests/sim/ghsim.py`: PRs, CI with a delay, BEHIND/CLEAN, auto-merge armed on opened/synchronize/edited once CI passed and the PR is up to date) and a fake `claude` (`tests/sim/claude.py`: commits, walks the phases, runs `cw review`/`cw pr`/`cw ci`, fixes a CI failure, then stays open at the prompt). Zero model tokens, about 1.5 minutes, run in the `checks` CI job. Scenarios: five tickets with a dependency graph at `--max 2` and `--max 3`, a ticket added by a second `cw run`, starts that meet a locked ref, an injected CI failure, a failed `cw start`, sessions left open after `ci-pass`, detach and reattach. Each prints one verdict line.
- Symptom 1: a stacked PR (005 on 003) stayed open forever after 003 merged. Cause: `cw restack` force-pushed while the PR still targeted `ticket/003`, then retargeted it; the automerge workflow arms on `synchronize` into `main` only and never on a base edit. Fix: retarget before the push (undone if the lease rejects it); `edited` added to the automerge triggers, for GitHub's own retarget when a merged blocker's branch is deleted. Projects need `python3 scripts/setup.py --refresh` for the workflow. Smoke: the retarget precedes the push; failed before the fix.
- Symptom 2: a session's `cw ci` exited 1 with "PR #N is merged" when auto-merge landed between two polls; with a 20 s poll and minutes of CI that is the usual case for an up-to-date PR. Fix: a merged PR prints `pass` (exit 0) and leaves the phase to `cw watch`. Smoke: failed before.
- Symptom 3: after every ticket merged, the `cw-run` window sat at "Press Enter to close", the dead window of the pilot. Fix: an all-merged loop closes its own window with a tmux message; one that ends with work left keeps it. Smoke: failed before.
- Symptom 4: a failed `cw start` (a passing fetch or network error) waited for you to close its window. Fix: after 30 s (`CW_RUN_RETRY`) the loop prints the error, closes the window and starts the ticket again, once per failure; a second failure stays on screen. Smoke: failed before.
- Seen, not changed: a CI fix after `pr` re-enters the running count, so it can exceed `--max` for a while (documented). Windows of merged tickets keep their idle sessions open, and the `watch` window keeps running after the loop ends: cw run never closes a live session.
- Test knob: `CW_WATCH_POLL` (seconds per `cw watch` tick, default 5).

## cw run for AFK: the second sim round (0.2.37)

- Harness: `tests/sim-run.sh` grew to 19 scenarios plus seeded fuzz (`tests/sim/plan.py`, `SIM_SEEDS`): a session waiting at a prompt overnight and a crashed session (afk), a reboot mid-run, a conflict fixed by hand, squash merges with deleted head branches, a plugin.json repo, a GitHub API outage, flaky CI and a CI failure that ends at `blocked-ci`, a time limit after the PR, spec-review failures, `cw watch` dying, Codex builds and reviews (`tests/sim/codex.py`, a fake companion), and 10 to 14 random tickets with every self-healing fault at once. The fake GitHub enforces the spec-compliance line and reports a projected API rate at real intervals.
- A session waiting for you was invisible: `stalled` needs a dead session. Fix: a Notification hook (`permission_prompt`, `elicitation_dialog`, `agent_needs_input`, and `idle_prompt` before the PR) sets `waiting`, sends `NNN waiting` once, and `cw run` marks `NNN!`; every PostToolUse and UserPromptSubmit clears it. `idle_prompt` at any phase sets `idle_at`.
- PRs stuck behind main for good: a session left at the prompt at phase `ci` (after a limit block, or after `cw ci` gave up during an outage) held `cw sync`, which skipped every live session but one at `ci-pass`. Fix: sync goes ahead for an idle (`idle_at`) or limit-blocked session.
- A stacked ticket counted merged before it was built: with no commit yet its branch points at its blocker's tip, which the blocker's merge commit brought into main. Fix: git decides merged only for a tip that none of the ticket's blockers' branches holds; gh decides the rest.
- After a reboot a new `cw run` skipped every ticket with a worktree, and a session that died mid-build was never started again. Fix: resume a cut-off build (worktree, phase, no live session, no PR); restart a session that ended before its PR once (a crash exits non-zero, so it is told apart from a failed start by the session-start time).
- `cw review` and `cw pr` disagreed on the diff ("the review is stale" in a loop) when a blocker merged between them: the fingerprint base followed whatever `origin/main` the last fetch of any process left. Fix: when the branch shares commits with a blocker counted merged that `origin/main` lacks, `fingerprint_base` fetches main first.
- `cw restack` refused (and `cw sync` retried silently every poll) when a PR opened after its blocker merged targets main from the start, and when a ticket started from main after its blocker merged was told to restack by the skill. Fix: follow the merged blocker the branch sits on; a ticket that is not stacked exits 0; a restack sync cannot finish sets `blocked-sync`.
- The loop exited (exit 1) while a ticket waited on you, so your fix needed a new `cw run`; a blocked ticket kept its `--max` slot and counted as moving while its session stayed open. Fix: the loop waits, says `waiting for you: ...` once and sends a Notification; blocked and waiting tickets free their slot; a PR stacked on them does not count as moving.
- A GitHub outage or rate limit read as "no usable token" and stopped `cw pr`; `cw ci` gave up after 3 errors (60 s). Fix: passing errors (5xx, timeouts, rate limits) are waited out for `CW_GH_WAIT` (120 s) by `need_gh`, `cw ci` and the gh writes; `gh pr create` first looks for a PR that landed although gh failed.
- `cw watch` ending or crashing stopped every sync silently. Fix: it writes `<state dir>/watch.pid`; the loop opens its window again when no `cw watch` runs (tmux shows `sh` for that pane, so the pane cannot tell).
- API use: `cw watch` polled every ticket, merged ones included, every 30 s (6,000 calls an hour on a 50-ticket project; the limit is 5,000). Fix: one `gh pr list` per poll or pass, cached for `CW_PR_TTL` (10 s); about 1,200 calls an hour for 14 tickets.
- Also: the loop logs to `<state dir>/run.log` and sends `cw run: M/N merged` at its end. Test knobs: `CW_RUN_RETRY`, `CW_RUN_WATCH_GRACE`, `CW_GH_WAIT`, `CW_PR_TTL`, `CW_WATCH_POLL`.
- Not covered by the sim (a real run must show): the model's own judgment (a real session may stop, ask or wander where the fake follows the skill), GitHub's real event timing, and a laptop that sleeps.

## Antigravity CLI (`agy 1.5.28`) verification spike

Verified against `agy 1.5.28` (`antigravity.google/docs/{cli/reference,cli/headless,hooks,permissions,sandbox,plugins,build-plugins,skills,rules,subagents}.md`) and live runs.

1. **Headless and interactive sessions**
   - Interactive with first prompt in a dir: `agy --model <model> --effort <effort> --sandbox --settings <file> -i "/build NNN ..."` in the worktree. Both `-i` and `-p` take the prompt as their immediate argument: placing another flag right after `-p` failed live (`Error: -p took "--model" as its prompt`, exit 2). Interactive TUI prompts `"Do you trust the contents of this project?"` in a new directory unless `trustedWorkspaces` in `--settings` contains that directory (verified live in tmux).
   - Headless one-shot: `agy -p "<prompt>" --model <model> --effort <effort> --output-format text|json|stream-json --disable-slash-commands`. No `--append-system-prompt` or `--tools` CLI flag exists.
   - Read-only review: a custom agent Markdown file (`.agents/agents/<name>.md` with `mainAgent: true`, `tools: [read_file]`, and system prompt in its body) selected with `--agent <name>` drops write and shell tools from the model's toolset (verified live: `run_command` and `write_file` unavailable). Pairing `--settings` with `permissions.deny: ["command(*)", "write_file(*)", "mcp(*)", "read_url(*)", "execute_url(*)"]` also hard-denies shell and writes while permitting `read_file` (verified live).
   - No-tools mode: custom agent with `excludeDefaultComponents: true` and `tools: []` replied `NOTOOLS_OK` with no tools available.
2. **Hooks**
   - Locations: `.agents/hooks.json` (workspace), `~/.gemini/config/hooks.json` (global), or `<plugin-root>/hooks.json` (native plugin; must sit at plugin root, not `hooks/hooks.json`; hook `cwd` is `<plugin-root>`, so relative `./scripts/...` paths are used).
   - Native events (6 total, verified via `agy plugin validate --json` and live runs): `SessionStart`, `PreInvocation`, `PostInvocation`, `PreToolUse`, `PostToolUse`, `Stop`. `Notification` and `UserPromptSubmit` in native `hooks.json` emit validation warnings as unknown events and are ignored (`UserPromptSubmit` exists only in Agent Plugins 1.1.0 portable `hooks.json`, which lacks `matcher` and `overwrite`).
   - Stdin JSON uses camelCase: common fields `hookEventName`, `cwd`, `conversationId`, `rootConversationId`, `workspacePaths`, `transcriptPath`, `artifactDirectoryPath`, `modelName`, `lastUserInput`; tool events add `toolCall: {id, name, args}`, `stepIdx` (and `PostToolUse` adds `result`, `error`); `PreInvocation`/`PostInvocation` add `invocationNum`, `initialNumSteps`; `Stop` adds `executionNum`, `terminationReason`, `fullyIdle`, `continuationActive`, `error`.
   - Blocking and rewriting: user/workspace/plugin hooks MUST exit `0` and print JSON on stdout; non-zero exit fails open. Verified live:
     - `PreToolUse` deny: `{"decision": "deny", "reason": "..."}`
     - `PreToolUse` rewrite: `{"decision": "allow", "overwrite": {"CommandLine": "..."}}` (`PostToolUse` sees the rewritten args)
     - `PostToolUse` result replace: `{"overwriteResult": "..."}` (CLI `v1.5.21+`)
     - `Stop` block: `{"decision": "continue", "reason": "..."}` (next `Stop` receives `continuationActive: true`)
   - Tool names and arg keys (verified live in transcript & hooks): `run_command` (`CommandLine`), `read_file` (`Path`, `StartLine`, `EndLine`, `ByteOffset`), `write_file` (`Path`, `Content`), `edit_file` (`Path`, `Target`, `Replacement`, `Edits`).
   - Claude-to-Antigravity mapping: `SessionStart` -> `SessionStart`; `PreToolUse` (`*`, `Bash`, `Edit|Write|MultiEdit`, `Read`) -> `PreToolUse` (`*`, `run_command`, `edit_file|write_file`, `read_file`); `PostToolUse` -> `PostToolUse`; `Stop` -> `Stop`; `UserPromptSubmit` -> `PreInvocation` (`invocationNum == 0`); `Notification` -> missing.
3. **Waiting signal**
   - `agy` has no `Notification` hook.
   - Fallback: on an allowed `Stop` with `fullyIdle: true`, mark `idle_at`; if `build_phase(s)` is not in `PR_LATE` and not `blocked-*` or `merged`, also set `waiting="idle_prompt"` and notify `<n> waiting`. `PreInvocation` (`invocationNum == 0`) and `PostToolUse` clear `waiting` and `idle_at`.
   - Limitation: cannot catch a mid-turn interactive permission prompt (`Stop` fires only at turn end). Unattended sessions must avoid permission prompts via `--sandbox` and `--settings` (`accept-edits`, `proceed-in-sandbox`, explicit `permissions.allow`).
4. **Sandbox and permissions**
   - OS terminal sandbox on Linux uses kernel namespaces (`--sandbox` / `enableTerminalSandbox: true`); macOS uses `sandbox-exec`, Windows uses AppContainer.
   - Fine-grained permission engine (`Deny > Ask > Allow`) supports `command(...)`, `read_file(...)`, `write_file(...)`, `read_url(...)`, `execute_url(...)`, `mcp(...)`.
   - No workspace `.agents/settings.json` is auto-loaded; pass session-only settings with `--settings <file>`.
   - Verified live in a git worktree: `--sandbox --settings <file>` with `enableTerminalSandbox: true`, `toolPermission: "proceed-in-sandbox"`, `agentMode: "accept-edits"`, `trustedWorkspaces: [wt]`, `permissions.allow: ["write_file(<main>/.git)", ...]`, `permissions.deny: ["command(gh pr merge)", "command(git push origin main)"]` permitted `edit_file`, `git commit`, and writes under `<main>/.git/coding-workflow/state/`, while denying `gh pr merge 1`. On hosts without unprivileged user namespaces, hooks are the sole enforcement.
5. **Skills and plugins**
   - Multi-tool plugin layout: `.antigravity-plugin/plugin.json` + root `hooks.json` coexist with `.claude-plugin/plugin.json` + `hooks/hooks.json`; skills in `skills/<name>/SKILL.md` are invoked as `/<name> <args>` (verified live: `/echo-arg 001` delivered `001`). Rules auto-load from `AGENTS.md` and `GEMINI.md` at repo root.
   - `agy plugin install <path>` installs to `~/.gemini/config/plugins/<name>/`; `agy plugin list --json` outputs `name`, `enabled`, `version`, `path`, `skills`, `agents`, `hooks`; `agy plugin validate --json <path>` validates manifests and hooks.
6. **Usage and limits**
   - Transcripts live at `~/.gemini/antigravity-cli/brain/<conversationId>/.system_generated/logs/transcript.jsonl` (passed in `transcriptPath`).
   - Verified live: summing `input_tokens`, `output_tokens`, `cache_read_tokens` across `PLANNER_RESPONSE` entries matches `agy -p --output-format json`'s `usage` object (`cache_write = 0`). Both `Timeout:` and `Budget:` limits work for Antigravity.
7. **Models**
   - `agy models` lists slugs such as `gemini-4-hydrogen-{low,medium,high,xhigh}`, `gemini-4-neon-{low,medium,high,xhigh}`, `gemini-4-carbon-{low,medium,high}`.
   - Verified live: `--model gemini-4-hydrogen --effort low` succeeds, while `--model gemini-4-hydrogen-medium --effort low` exits 1 (`conflicts with --effort=low`). Pass a base model with `--effort`, or omit `--effort` when the model slug already encodes a tier. No advisor (`advisor = None`).
8. **Environment**
   - Verified live from `env -i`: `agy` exports `ANTIGRAVITY_AGENT`, `ANTIGRAVITY_AGENTAPI_EXE`, `ANTIGRAVITY_APP_DATA_DIR`, `ANTIGRAVITY_CONVERSATION_ID`, `ANTIGRAVITY_CSRF_TOKEN`, `ANTIGRAVITY_LS_ADDRESS`, `ANTIGRAVITY_LS_VERSION`, `ANTIGRAVITY_PROJECT_ID`, `ANTIGRAVITY_SOURCE_METADATA`, `ANTIGRAVITY_TRAJECTORY_ID` (and parent/app sessions also export `ANTIGRAVITY_ROOT_CONVERSATION_ID`, `ANTIGRAVITY_AUTH_SUCCESS_APP`, `ANTIGRAVITY_VSCODE_HOST`). Strip `ANTIGRAVITY_*` before nested calls.
   - Config/data dirs: `~/.gemini/antigravity-cli/` and `~/.gemini/config/`. Auth check: `agy login --status` (exit 0 when signed in). Version: `agy --version` (`1.5.28`).

## Antigravity simulation round (0.2.38)

- Harness: `tests/sim/agy.py` + `SIM_PROVIDER=claude|antigravity` in `tests/sim-run.sh` and `tests/sim/plan.py` run all 19 scenarios plus fuzz seeds 1–8 with zero model tokens (under `antigravity`, `$SIM/bin/claude` exits 99 if ever called, `sc_codex` checks early `Builder: codex` refusal, and `agy.py` fires real camelCase `hook.py` payloads including `Stop(fullyIdle=True)` waiting/idle fallback and `PreInvocation(invocationNum=0)` clearing).
- Symptom 1: `cw watch` and `cw sync` crashed in the first Antigravity sim run with `KeyError: 'ticket'` at `scripts/cw` `sync_run()`. Cause: `antigravity.py` `session_cmd()` wrote `001.agy-settings.json` directly into `<state dir>`, and `states(root)` globbed `d.glob("[0-9]*.json")` without checking numeric stems. Fix: write per-session settings into `<state dir>/agy/NNN.json`, update `antigravity.settings_paths()`, and filter `states(root)` by `f.stem.isdigit()`. Test: `# 042` in `tests/smoke.sh` verifies `cw status show` and `cw sync` ignore `state/agy/001.json` and stray `001.extra.json` (failed before the fix).
- Symptom 2: in fuzz seed 6 (`antigravity`), ticket `006` (`Blocked by: #003, #005`) opened PR `#8` targeting unmerged `ticket/005`, hit an injected CI failure, committed a fix, saw `#003` had merged, ran `cw restack 006`, stopped on `the PR of blocker ticket 005 is not merged into main`, and stalled in `review`. Cause: both fake builders (`tests/sim/claude.py` and `tests/sim/agy.py`) looped over every `Blocked by:` ticket even when the open PR already targeted another unmerged blocker (`baseRefName == "ticket/005"`). Fix: inspect the open PR's `baseRefName` first and only run `cw restack` when that base PR (or any blocker before a PR exists) has merged. Replayed fuzz seed 6: passed.
- Symptom 3: in fuzz seed 3 (`claude`), ticket `006` (`Blocked by: #004, #003`, `squash`, `deleted branches`) passed `cw review 006` while `004` was open, `cw restack 006` moved the branch (making `cw pr 006` report `review is stale`), then the re-review ran 250 ms before `004` squash-merged so the second `cw pr 006` saw a changed base diff (`origin/main` without `004`'s branch commits) and returned `review is stale` again, causing the one-shot handler to quit. Cause: both fake builders only retried `review is stale` once without re-checking `maybe_restack()`. Fix: bounded 3-attempt retry loop in `review_and_pr()` re-running `maybe_restack()` and `cw review` before retrying `cw pr`. Replayed fuzz seed 3: passed.
- Symptom 4: scenario `sc_lock` in `tests/sim-run.sh` printed `sed: can't read .../claude-001.log` under `SIM_PROVIDER=antigravity`. Fix: read `$SIM/${SIM_PROVIDER}-001.log`.



