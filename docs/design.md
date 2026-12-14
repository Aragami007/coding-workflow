# Claude Code workflow:

## Final workflow

Claude drives every phase, Codex builds or reviews per ticket, and the merge queue merges every ticket PR that passes its gates. You merge the docs PRs and `fix/*` PRs.

| Role | Who | Rule |
| --- | --- | --- |
| Driver | Claude | Runs every phase, owns files, hooks and the final call |
| Builder | Claude or Codex | Set per ticket. Codex takes tickets whose acceptance check fits in one line. Claude takes anything that shapes an interface or leaves a spec question open. |
| Reviewer | The vendor that didn't build | Code is never reviewed by the vendor that wrote it |
| Merger | The queue (GitHub auto-merge) for `ticket/NNN` PRs; you for docs PRs and `fix/*` PRs | The queue merges a ticket PR whose spec compliance passes, whose CI is green and which is up to date with `main`. `cw hold NNN` stops one PR. A session never merges |

| # | Step | Who | Output |
| --- | --- | --- | --- |
| 1 | `/grill-with-docs` | Claude (Opus) | `GLOSSARY.md`, `docs/adr/` |
| 2 | `/to-spec` (same session) | Claude | `docs/specs/<feature>.md` |
| 3 | `/codex:adversarial-review` (risky specs only) | Codex | Findings, before any code exists |
| 4 | `/tickets` (fresh context) | Claude | `docs/tickets/NNN-*.md` |
| 5 | `/build NNN` (in its own worktree) | Builder, then a fresh-context review (same vendor unless you ask for cross-vendor) | Commits with check evidence |
| 6 | `pr` (end of `/build`) | Claude | PR: Summary, Evidence, Merge Danger |
| 7 | Merge (one-way doors get an adversarial review first: `cw hold NNN` the PR) | The queue for ticket PRs, you for the rest |  |
| 8 | `/retro` (weekly or after a bad session) | Claude | Lint rules, hooks, `CODING_STANDARDS.md` lines |
| Optional | `/ponytail-audit` (occasionally) | Claude | Ranked list of what to delete or simplify in the whole repo |

## Inside /build

Each ticket runs in a fresh session or worktree and ends in a PR with test evidence.

1. **Note the start point.** Confirm the session is in the ticket's own worktree, then record the start commit, which becomes the review base.
2. **Confirm the data shape** from the ticket, or correct it in the ticket file. A new domain term gets a one-line entry in GLOSSARY.md in the same commit.
3. **Build** with two rules active:
   - **`tdd`** owns the loop: one failing test, then the code to pass it, at the seams named in the ticket.
   - **`ponytail`** owns how much code gets written. The builder works down its six questions: does it need to exist, is it already in the codebase, the standard library, a dependency you already have, can it be one line, otherwise the minimum.
   - **When Codex builds,** the brief is the ticket file plus a pointer to ponytail's `SKILL.md`. Codex doesn't load the plugin's skills, so it reads the file instead, and that costs Codex tokens, not Claude's.
4. **Run the checks.** `./check fast` runs after each edit, and `./check full` must pass at the Stop hook.
5. **Check the scope.** The scope guard already blocks Claude's edits outside "May edit"; this step checks Codex's edits against the same list. Anything outside goes back to the builder.
6. **Review.** `cw review NNN` picks the reviewer from the ticket's builder: by default its own vendor in a fresh context (a headless read-only Claude with the `reviewer` agent's rules for a Claude build, Codex for a Codex build); `--cross-vendor` (from `cw start NNN --cross-vendor-review`) picks the other vendor. Codex runs only when you choose it: `Builder: codex` or the flag; it checks the diff against the ticket and `CODING_STANDARDS.md`. Both reviewers also flag domain names that conflict with GLOSSARY.md or appear in its Avoid lists. Claude then fixes correctness and naming findings only.
7. **Commit and open the PR** using the `pr` template. The failing and passing test runs are the before and after.

### Ticket template

```markdown
# NNN: <title>
Blocked by: #MMM | none
Builder: claude | codex
## Data shape
## Delivers
## May edit
## Must not touch
## Check
```

`Delivers` and `Data shape` use `GLOSSARY.md` terms.

`Delivers` and `Check` list the edge cases explicitly, and `/code:tickets` adds "be ambitious" where completeness matters, because ponytail and Claude's own defaults both lean toward building the minimum.

## Worktree per ticket

Every ticket is built in its own git worktree from the first edit until its PR merges, and no build ever edits the main checkout.

| Stage | What happens |
| --- | --- |
| Start | `cw start NNN` (a script, no tokens) creates `.worktrees/ticket-NNN` on branch `ticket/NNN`, copies the `.worktreeinclude` files, and launches `claude` there running `/code:build NNN`. The base is `main`, or the blocker's branch when the ticket is stacked. It records the ticket's Timeout and Budget and the start time |
| Build | The builder works only in this worktree. `cw codex NNN` runs Codex in that worktree, so it edits the same files |
| Fixes | Review fixes, Codex follow-ups and PR comments reuse the same worktree and branch |
| Stacked tickets | When the blocker merges, the dependent branch rebases onto `main` inside its own worktree |
| Merged | `cw clean` removes the worktree and deletes the local branch, only when `gh` reports the PR merged, the worktree has no uncommitted changes, and the branch tip and worktree `HEAD` are the PR's head commit or an ancestor of it, and `HEAD` is on the ticket branch (same rule with `--closed`). A branch that another worktree has checked out or is rebasing is kept |
| Closed without merge | The worktree stays until you run `cw clean --closed`, so no work disappears silently |

Enforcement:

- **`/code:build` checks first.** Outside the ticket's worktree it stops and prints the `cw start NNN` command.
- **A pre-edit hook** refuses file edits from a build session that is outside its ticket's worktree. Codex edits are confined by the sandbox and checked afterwards by the scope check in /code:build.
- **The dashboard** shows each ticket's worktree and branch, and flags a merged ticket whose worktree still exists.
- **`.worktrees/` is gitignored.** Claude Code's own cleanup only touches worktrees it created, so `cw start` worktrees stay until `cw clean`.

## Repo files and enforcement

Each repo carries a short shared instruction file, the domain docs, a `check` script and the hook config.

```text
AGENTS.md              ~30 lines: commands, gotchas, decisions, a pointer to GLOSSARY.md (read by Claude and Codex)
CLAUDE.md              @AGENTS.md + Claude-only lines
GLOSSARY.md            domain terms only, created when the first term is settled
CODING_STANDARDS.md    judgement calls only, read by reviewers, never builders
docs/adr/  docs/specs/  docs/tickets/
check                  ./check fast | ./check full (silent pass, terse fail, exit 2)
.claude/settings.json  hooks + deny rules
.claude/agents/reviewer.md
```

Ponytail covers simplicity and surgical changes, so `AGENTS.md` carries no lines on them.

Enforced every time:

- **Stop hook:** `./check full`, only inside `ticket-*` worktrees, so grilling and spec sessions never run the suite. Failures go to stderr and exit code 2 blocks the stop; `onFailure: "block"` keeps a crash in `run-check.sh` from letting the turn end. Claude Code overrides the hook after 8 blocked stops in a row (`CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`). It also catches Codex's edits made through shell commands.
- **Post-edit hook:** `./check fast`.
- **Scope guard (pre-edit hook):** blocks edits outside the ticket's "May edit" with exit code 2, allowing only the ticket's own file and `GLOSSARY.md`.
- **Pre-command hook:** full output goes to a log; Claude gets the error-matching lines, the tail and the log path.
- **Time limit and token budget (pre-tool and Stop hooks):** a ticket's `Timeout:` and `Budget:` lines bound its session. Past either, the hook sets `blocked-timeout` or `blocked-budget`, denies every gated call except `cw status` and the summary in `<state_dir>/NNN.stop.md`, and `cw start NNN` refuses until `--extend <minutes|tokens>` raises the limit. Usage is counted at most once a minute. One pre-tool hook checks every tool call. A ticket with neither line has no limit. Stop counts usage again. The Stop hook lets any `blocked-*` session stop. A ticket blocked after its PR keeps its earlier phase for `cw sync` and `cw run`, so the PR stays in the queue. Only `cw start` or a merge lifts the block. A later `pr`, `ci` or `ci-pass` write moves the phase it resumes from; any other later phase (a sync conflict, a CI failure, a fix) is not recorded, because its cause stays: the next `cw sync` or `cw restack` meets the same conflict, and `ci_failed` keeps the CI count. `--extend` resumes at CI only when the block came at `pr`, `ci` or `ci-pass` and the spec review did not fail. A block during a CI fix (`fixing`, `checks`, `review`) or at `blocked-ci` restarts the build from the top (`queued`), and `cw sync` and `cw run` then stop treating its PR as open until it reaches `pr` again.
- **Read guard:** lockfiles and dependency folders are always refused; a whole-file read of a file over 50 KB is refused with a message to read with offset and limit.
- **Deny rules:** `.env*`, secrets, generated folders, lockfiles, dependency folders, `gh pr merge` and `git push` to `main`.
- **Sandbox:** `/sandbox` on for build sessions, confining shell commands, including Codex launched through the plugin, at the OS level (confirmed in phase 0).
- **Codex review gate:** off unless you're watching. It can burn quota in long loops.
- **Sandbox probe:** `cw doctor --sandbox`, run by you outside the sandbox, builds a scratch repo with `setup.py` and starts one headless Claude session in it, so the template's settings apply. Stand-ins for `cw`, the Codex companion and `gh pr create` (at paths or names the exclusions match), and a `git push` to a scratch remote, must each write outside the sandbox. Each command has the form the skills call, and a subcommand the workflow needs is probed even when the template lost its exclusion. A write outside the repo, to `.git/config` and to `~/.ssh` must fail, after `cw` showed it can write there itself; `gh auth status` must work. `cw` judges each probe from the files and exit codes left behind, never from the session's reply. A pass records the Claude Code version in `~/.config/coding-workflow/sandbox-probed`; plain `cw doctor` suggests the probe when the installed version differs. `tests/e2e.sh real` runs it first.

Set outside the plugin, once:

- **GitHub branch protection on `main`:** branches must be up to date; the `spec-compliance`, `version` and `blockers` checks and the repo's other CI jobs are required; admins included; force-pushes and deletion blocked; the repo allows auto-merge. No required approval, because GitHub doesn't let you approve your own PR. `cw doctor` checks it and `cw doctor --fix`, run by you outside the sandbox, sets it. The `gh pr merge` deny rule stays: a session never merges or arms auto-merge. The `automerge` workflow arms auto-merge on `ticket/*` PRs into `main` with `GITHUB_TOKEN` (the `hold` label keeps it off), and GitHub does the merge. A merge GitHub makes that way does not close the PR's `Closes #N` issue, so `cw issues` and `cw clean` close the open issue of every merged ticket. The three gate jobs run the check scripts from `main`, not from the PR, so a PR cannot loosen the scripts. GitHub still runs a `pull_request` workflow file from the PR itself, so a PR that edits `.github/workflows/` needs a person's eyes: `cw hold NNN` it.
- **A stop for runaway runs:** interactive sessions can't use `--max-turns` or `--max-budget-usd`, so each ticket carries its own Timeout and Budget. Set a spend limit too if usage credits are on. Stall detection and notifications cover the rest.
- **Auto mode tuning,** if any, in `~/.claude/settings.json` (project settings are ignored for `autoMode`), keeping `"$defaults"` in every list.

## Repo template

The template covers what is the same in every project; architecture is decided per project in `/grill-with-docs` and recorded as an ADR.

| Mode | When | What `/code:setup-workflow` adds |
| --- | --- | --- |
| New repo | Empty or near-empty repo | Workflow files plus a language skeleton. Python: `pyproject.toml` with ruff, basedpyright and pytest configured, `src/<package>/`, `tests/` mirroring `src/`, one passing smoke test |
| Existing repo | Any repo with code | Workflow files only. `check` is built from the tools the repo already uses, and no code is moved |

Not templated: layers, per-feature folders and module boundaries.

Where the structure saves tokens:

| Mechanism | Saving |
| --- | --- |
| Conventional layout | Claude guesses paths (`src/pkg/x.py` and `tests/pkg/test_x.py`) instead of searching, and `AGENTS.md` describes only departures from it |
| One module per folder | A ticket's "May edit" is one folder: smaller diffs and reviews, fewer merge conflicts between parallel tickets |
| Small interfaces | A ticket reads a module's interface, not its internals |
| Mirrored tests | The single-test command is obvious, and `./check fast` runs only the changed file's tests |
| Read guard | Deny rules and a pre-read hook refuse lockfiles, `.venv/`, `node_modules/`, `dist/` always, and whole-file reads of files over 50 KB, so the agent reads line ranges instead |

The template does not change the cost of writing, testing or reviewing code; it cuts the exploration before it. The phase 9 dogfood run measures the effect with `/usage`.

## Plugin and token budget

The plugin holds 13 skills, and only 6 of them add a line to every session.

| Source | Skills | Always loaded? |
| --- | --- | --- |
| Matt (8) | `grill-with-docs`, `to-spec`, `retro` | No, typed only |
| Matt | `grilling`, `domain-modeling`, `tdd`, `pr`, `writing-for-agents` | One-line description each |
| ponytail (1) | `ponytail` (the `SKILL.md` only, not its plugin or hooks) | One-line description |
| Yours (4) | `tickets`, `build`, `setup-workflow`, `troubleshoot` | No, typed only |

On top of the 13:

- **Agents:** `reviewer` (Read, Grep and Glob only). Broad searches use Claude Code's built-in Explore agent.
- **External:** the Codex plugin (`openai/codex-plugin-cc`).
- **Optional:** `ponytail-audit`, for the occasional repo-wide audit.

There is no separate `principles` skill. Data shape lives in the ticket, Prove It Works in the Stop hook and the evidence requirement, and simplicity and root causes in ponytail.

Patches to the copied skills:

- **`to-spec`:** writes local files, no tracker setup.
- **`tdd`:** points at the reviewer and ponytail instead of `codebase-design` and `code-review`.
- **All copied skills:** drop the `agents/` subfolders.

Token budget:

- **Always loaded:** about 30 lines of `AGENTS.md` plus 6 one-line descriptions. Everything else loads only when used.
- **Fresh context per ticket.** `/clear` after two failed corrections.
- **Codex work stays outside Claude's context.** Codex runs in its own process with `--background`, and only its terse report (one line per finding, `file:line`) enters Claude's context.
- **Model per phase:** Opus to grill and review, Sonnet to build Claude's tickets, and Codex `--effort` set per ticket.

## Glossary

`GLOSSARY.md`, kept by Matt's `domain-modeling` skill, is the single source of domain names for code, tests, tickets and PRs.

| Step | Glossary role |
| --- | --- |
| `/grill-with-docs` | Writes it: settles terms, lists rejected synonyms under *Avoid* |
| `/tickets` | Reads it: `Delivers` and `Data shape` use its terms |
| `/build` | Extends it: a new domain term from the data-shape step gets a one-line entry in the same commit |
| Review (reviewer agent and Codex brief) | Checks it: flags names that conflict with it or appear under *Avoid* |
| `tdd`, `pr` | Read it for test names and PR wording (built into Matt's skills) |

Rules:

- **Definitions only.** One or two sentences on what a thing is. Types and fields live in tickets and code, decisions in ADRs.
- **Pulled, not loaded.** `AGENTS.md` holds one pointer line: "Domain terms: GLOSSARY.md. Use these names in code, tests, tickets."
- **Codex never reads it directly.** Tickets written in its terms carry the vocabulary to Codex.
- **`domain-modeling` stays Claude-triggerable,** because `/grill-with-docs` calls it through the Skill tool. Its body is about 470 words, loaded only when terminology is in play.

## Environment

The workflow runs on Omarchy, with the Claude Code CLI in VS Code's integrated terminal as the main surface and extra terminal tiles for parallel tickets.

| Surface | Use |
| --- | --- |
| CLI in VS Code's terminal | Main surface. Grilling, specs, tickets, builds; specs and diffs open beside it |
| Extra Hyprland terminal tiles | One `cw start NNN` per tile for parallel builds, plus one tile for `cw watch`; or `cw run NNN ...` opens the tmux windows for you |
| Claude desktop app | Optional. Installable from Omarchy's Install > AI menu; not needed for parallel builds |
| Web / cloud sessions | Not for Codex steps: they lack the local `codex` login |
| Phone (Remote Control) | Monitoring long runs only |

Setup notes:

- **VS Code build:** `code` (Code - OSS, Open VSX) or `visual-studio-code-bin` from the AUR via `paru`. Either works, because the workflow runs in the terminal; pick the AUR build only for Marketplace extensions.
- **Packages:** `git`, `github-cli`, `nodejs`, `npm`, `jq`, `uv`, `ruff` from the Arch repos; the Codex CLI from npm (the plugin needs Node.js 18.18+); `basedpyright` via `uv tool install basedpyright`. Confirm names with `pacman -Ss` before scripting.
- **Pre-installed agent skills:** Omarchy installs an `omarchy-app` skill for Claude Code and others. Run `/context` after setup and remove global skills you don't use, since each adds a description to every session.
- **Worktrees:** a `.worktreeinclude` listing `.env` and other gitignored files the checks need.

## Providers

The AI CLI lives behind `scripts/providers/` (`__init__.py`, `claude.py`, `antigravity.py`). Every repo selects one in `.code/config.json` (`{"provider": "claude" | "antigravity"}`); absent defaults to `claude`. Ticket builders stay explicit (`Builder: claude | codex | antigravity`), and `cw start` refuses a builder outside the repo provider's `VALID_BUILDERS`.

| Capability | `claude` (default) | `antigravity` (`agy`) |
| --- | --- | --- |
| Ticket sessions (`cw start`) | `claude --model sonnet --effort <e> --advisor opus /code:build NNN` | `agy --model <m> --effort <e> --sandbox --settings <state/agy/NNN.json> -i "/build NNN"` (base model `gemini-4-hydrogen`; `--effort` omitted if model slug carries a `-(low\|medium\|high\|xhigh\|max)` suffix) |
| Headless spec review (`cw review`) | `claude -p --tools Read,Grep,Glob` with `.claude-plugin/reviewer.md` | `agy --agent cw-reviewer --disable-slash-commands -p` with scratch `.agents/agents/cw-reviewer.md` (`tools: [read_file]`) and `permissions.deny` |
| Time & token limits | `Timeout:` and `Budget:` enforced by `PreToolUse` (`limit`) and `Stop` hooks over Claude transcript JSONL | `Timeout:` and `Budget:` enforced by `PreToolUse` (`limit`) and `Stop` hooks over Antigravity `PLANNER_RESPONSE` transcript JSONL |
| Advisor | `opus` (`--advisor opus`) for Claude builds | None (`SUPPORTS_ADVISOR = False`) |
| OS sandbox + hooks | `.claude/settings.json` (`/sandbox` + `hooks/hooks.json`) | `--sandbox --settings <state/agy/NNN.json>` from `templates/antigravity-settings.json` (`enableTerminalSandbox`, `proceed-in-sandbox`, `accept-edits`, `trustedWorkspaces`) + root `hooks.json` (`PreToolUse`, `PostToolUse`, `Stop`, `SessionStart`, `PreInvocation`); non-zero hook exits fail open in `agy`, so Antigravity hooks always exit `0` with camelCase decision JSON |
| Waiting signal | `Notification` hook (`permission_prompt`, `elicitation_dialog`, `agent_needs_input`, `idle_prompt`), cleared on `PostToolUse` and `UserPromptSubmit` | `Stop` with `fullyIdle: true` (`idle_prompt` fallback; sets `idle_at`, and `waiting` + `NNN waiting` before PR), cleared on `PostToolUse` and `PreInvocation(invocationNum=0)`; mid-turn interactive prompts have no hook signal |
| Codex companion (`Builder: codex`, `--cross-vendor`) | Supported | Refused early (`Codex` is Claude-only) |
| `cw doctor` + `--sandbox` probe | Checks `claude` CLI, `cw doctor --sandbox` probe, optional Codex plugin | Checks `agy --version`, `agy login --status`, `agy plugin list --json` / `.agents/hooks.json`; no sandbox probe (`cw doctor --sandbox` refuses cleanly) |

Switching a repo to Antigravity:

```text
agy plugin install <path-to-coding-workflow>
python3 <plugin-dir>/scripts/setup.py --provider antigravity
```

This writes `.code/config.json` (`{"provider": "antigravity"}`) and `.code/antigravity-settings.json` without creating `.claude/settings.json`. Optional keys in `.code/config.json` (`model`, `review_model`) or `CW_AGY_MODEL` override the default Antigravity model slug. New tickets in that repo set `Builder: antigravity`.

## Packaging

The workflow ships as one Claude Code plugin in its own GitHub repo, with no separate UI. The plugin is named code (the repo and marketplace stay coding-workflow), so its skills are typed with that prefix, as in `/code:build 004`.

```text
coding-workflow/
├── .claude-plugin/
│   ├── plugin.json          explicit "skills" list: only the selected skills
│   └── marketplace.json     installs from your own GitHub repo
├── skills/
│   ├── grill-with-docs/ grilling/ domain-modeling/ to-spec/
│   ├── tdd/ pr/ retro/ writing-for-agents/      copied from Matt, patched
│   ├── ponytail/                                SKILL.md only
│   ├── tickets/ build/                          new
│   ├── setup-workflow/                          one-time repo setup
│   └── troubleshoot/                            stuck-ticket diagnosis
├── agents/                  reviewer.md
├── hooks/hooks.json         Stop, post-edit, output trimming, session start
├── scripts/                 run-check.sh, scope-check, cw (start, clean, status, watch), statusline
├── templates/               AGENTS.md, CLAUDE.md, CODING_STANDARDS.md, ticket.md,
│                            check.python, settings.json, .worktreeinclude,
│                            skeleton/python/
├── LICENSE                  MIT
├── LICENSES/                Matt's and ponytail's MIT notices
├── VENDORED.md              source commit of every copied skill and the patches applied
└── README.md
```

- **Hooks work in every repo.** They call `run-check.sh`, which runs the repo's `./check` when it exists and exits quietly otherwise.
- **`/code:setup-workflow`** copies the templates into a repo, writes its deny rules, and checks that `codex` is installed, logged in, and that the Codex plugin is present. Typed once per repo, it never loads otherwise.
- **`/code:troubleshoot NNN`** is typed only, in a session started from the main checkout outside the sandbox. It reads the `cw diagnose NNN` evidence bundle, reproduces the failure in a scratch fixture one setting at a time, fixes the cause on a `fix/*` branch, records it in `docs/spikes.md`, and stops after 3 hypotheses that did not hold. It runs no command taken from the bundle. It never merges or pushes to main.
- **The Codex plugin stays separate** and updates on OpenAI's schedule.

Install:

```text
/plugin marketplace add Aragami007/coding-workflow
/plugin install code@coding-workflow
/plugin marketplace add openai/codex-plugin-cc
/plugin install codex@openai-codex
```

Maintenance: `cw pr` sets the `plugin.json` version (one patch above `origin/main`); CI's `validate` job runs `claude plugin validate . --strict`; re-copy upstream skills only on purpose.

## Status dashboard

Hooks and scripts write each ticket's state to a file, and a terminal window redraws from those files, so status costs no tokens and can't misreport progress.

**State:** one JSON file per ticket in `$(git rev-parse --git-common-dir)/coding-workflow/state/NNN.json`. Every worktree shares that folder, nothing in it is committed, and parallel tickets never write the same file.

| Event | Writer | Records |
| --- | --- | --- |
| Session starts in a `ticket-NNN` worktree | Session-start hook | Claimed, builder, start commit, time |
| Each `/build` step | One `cw status set NNN phase=…` call | Data shape, red, green, checks, review, fixing, PR |
| Every edit or tool call | Post-tool hook | Last activity, files changed, files outside "May edit" |
| Claude / Antigravity tries to stop | Stop hook | Check pass or fail, first failing line; on Antigravity with `fullyIdle: true`, also records `idle_at` and (before PR) `waiting="idle_prompt"` |
| Provider waits for you (permission prompt, question, idle) | Notification hook (Claude) or Stop idle fallback (Antigravity) | `waiting` before the PR (one `NNN waiting` notification), `idle_at` at any phase; cleared by `PostToolUse` and user prompt (`UserPromptSubmit` / `PreInvocation(0)`). Mid-turn prompts in `agy` have no hook event |
| Codex starts in the background | `/build` | Codex job ID |
| PR opened or merged | `cw watch` polling `gh pr list` | PR number, review state, merged |

**The window:** `cw watch` in its own Hyprland tile or the VS Code terminal panel.

```text
feature: rate-limiting        5/8 tickets merged  ███████████░░░░░  62%

 #    title                    builder  phase      check   review      PR   active
 004  token bucket store       codex    building   pass    —           —    12s ago
 005  per-route limits         claude   review     pass    2 findings  —    40s ago
 006  429 response + headers   claude   red        fail    —           —    3s ago
 007  admin override           —        blocked by 005
 008  metrics export           —        queued
```

`cw watch 006` shows one ticket: its steps with time in each, the last failing check line, files changed against "May edit", review findings and the PR link.

- **Status line:** each session's footer reads the same file, as in `006 · red · check fail`.
- **Notifications:** when a ticket's phase changes to `pr` or `blocked-*`, or its session starts waiting for you before its PR (`NNN waiting`, from Claude's `Notification` hook or Antigravity's `Stop(fullyIdle=True)` idle fallback), the user gets one Notification: an ntfy push (title and body `NNN phase` and nothing else, because ntfy.sh is public), `notify-send`, and in tmux the window renamed `NNN!` with a bell. `cw status set` runs in the sandbox, which reaches none of the three, so it only marks the change in the state file; the next hook (before a Bash call, after an edit, at Stop, and the limit hook on every tool call) sends it from outside. `cw ci`, `cw review`, `cw sync` and `cw restack` send their own, since no hook may follow. Each phase change that waits for a hook is kept and sent once. The tmux calls go to the session's own socket, and only while its server is the same one and the pane sits in the ticket's worktree; a socket outside tmux's own folder (`$TMUX_TMPDIR` or `/tmp`, then `tmux-<uid>`) is never contacted, so a `tmux -S` session elsewhere gets no tmux mark. Polling the same failed commit with `cw ci` again is no new change. tmux raises no bell flag on the window you are looking at; the `!` still marks it. A channel that is not set up is skipped; a failed send is dropped, not retried. `cw notify setup` writes the ntfy topic to `~/.config/coding-workflow/ntfy-topic` (mode 600), `cw notify test` sends on every channel and `cw doctor` lists the three (never a FAIL). The Stop hook also calls `notify-send` after three check failures in a row.
- **Stall detection:** no activity for 10 minutes and no live session marks the ticket `stalled`.
- **Run:** `cw run NNN [NNN ...] [--max N] [--once] [--dry-run] [--cross-vendor-review] [--no-watch]`, run by you outside the sandbox, starts the named tickets wave by wave (`--cross-vendor-review` is Claude-only; `cw run` checks the repo provider's builder rules up front and invokes the provider's launcher from `scripts/providers/`). From a terminal outside tmux the loop itself runs in window `cw-run` of tmux session `cw-<repo folder>` and you are attached to it (Ctrl-b d detaches; the loop keeps going); inside tmux the windows open in your current session and the loop runs where you typed it. One loop per repo: a second `cw run` hands its tickets to the running loop, which starts them on its next pass; an ended loop's `cw-run` window is closed when a new loop opens. A failed start whose window you close is started again. Fetches retry while another fetch holds a ref lock (several tickets start at once). Unless `--no-watch` or `--once`, it opens one window `watch` running `cw watch` (never a second): main requires PRs up to date, so after one PR merges the others wait for `cw sync`, which `cw watch` runs when main moves. A ticket is ready when `cw start` would accept it now (at most one unmerged blocker) and that blocker has reached `pr`. A blocker counts as merged when its PR is merged, or a merge commit brought its branch into main; a just-started branch points at a main commit and is not merged. Every pass (~30 s) it opens a window `NNN` running `cw start NNN`, at most `--max` (default 3) tickets running at once (window exists, phase before `pr`). A CI fix after `pr` puts its ticket back in that count, which can briefly exceed `--max`: a session cannot be paused, so the loop only starts nothing new until it falls. A `blocked-*` ticket and a session waiting at a prompt free their slot: neither makes progress while you are away. One `gh pr list` call per pass reads every PR (`cw watch` the same per poll), so the API use does not grow with the number of tickets; when it returns a full page of 200, the ticket's own query is used. A `blocked-*` or stalled ticket's window is renamed `NNN!` and one line is printed; so is a window whose `cw start` failed or whose session exited before its PR, which frees its slot; after 30 s the loop prints the error (or the session's exit code and phase), closes the window and starts the ticket again, once until its PR opens, and a second failure stays open with the error until you close the window. A session whose window closed before its PR (a crash, a closed window) is started again once the same way. A new loop resumes a ticket whose build was cut off (a reboot, a killed tmux server): a worktree, a phase, no live session, no PR. A session waiting for you (the Notification hook's `waiting`) is marked `NNN!` and printed once; a ticket at `pr` keeps the `!` its Notification set. When nothing moves but some ticket waits on you (`blocked-*`, waiting at a prompt, a start that failed twice), the loop says `waiting for you: NNN (why)` once, sends `cw run: M/N merged, waiting for you`, and keeps polling: your fix goes on without a new `cw run`. A PR stacked on a ticket that waits on you does not count as moving. It stops when every named ticket is merged (exit 0; its `cw-run` window then closes itself, tmux shows `cw run: all N tickets merged`, and `cw run: N/N merged` goes to your phone and desktop) or nothing is running, none can become ready and nothing waits on you (exit 1, the same message with `needs you`; the window stays with the summary until you press Enter). Every line of the loop also goes to `<state dir>/run.log`, with the time. Each pass it checks that a `cw watch` runs for the repo (its pid in `<state dir>/watch.pid`; tmux shows only `sh` for that pane) and opens the window again when none does. It never merges, answers a prompt or sends keys. `--dry-run` prints the waves from the `Blocked by:` lines and phases and calls no tmux.
- **Sync:** `cw watch` runs `cw sync` when the `origin/main` tip moves, or when a ticket reaches `pr`, `ci` or `ci-pass` after the last poll. Sync handles only those tickets, with a clean worktree and no working session: a session at `ci-pass`, idle at the prompt (`idle_at`, via `idle_prompt` on Claude or `Stop(fullyIdle=True)` on Antigravity) or blocked on a limit (its hooks deny every tool) does not hold the sync. `cw run`, `cw sync`, `cw status` and `cw watch` filter `<state dir>/[0-9]*.json` to numeric ticket stems (`f.stem.isdigit()`) so per-session provider files (kept in `<state dir>/agy/NNN.json`) never enter ticket state lists. A late `cw status set` never moves a ticket off `merged`. It merges `origin/main` (never a rebase, never a force push), sets the plugin version one patch above main's and pushes the merge commit. It runs no `./check`: it runs outside the sandbox, and the check is the ticket's own code; the push reruns the required CI checks, and "require branches to be up to date" holds the merge until they pass. A real conflict leaves the branch as it was and sets `blocked-sync`. A stacked ticket whose blocker has merged goes to `cw restack` instead; when the restack cannot finish without setting a block itself, sync sets `blocked-sync` with its reason, so it is never retried silently. Restack follows, among several blockers, the one the PR targets, else the merged one the branch sits on; a ticket that started from main after its blocker merged is not stacked, and restack exits 0 with nothing to do. It retargets the PR to `main` before the force-push: auto-merge is armed by the push (`synchronize`) of a PR into `main`, and the automerge workflow also arms on `edited`, for a PR GitHub retargets itself when the blocker's branch is deleted. `cw ci` that finds the PR already merged (auto-merge landed between two polls) prints `pass` and leaves the phase to `cw watch`.

## Implementation plan

The plugin is built in 10 phases, each closed by a check that can be rerun. Phases 0 to 7 are built with plain Claude Code in plan mode; from phase 8 on, the plugin builds itself with `/code:tickets` and `/code:build`.

| # | Phase | Builds | Blocked by | Closing check |
| --- | --- | --- | --- | --- |
| 0 | Spikes | Answers to the open questions below, written to `docs/spikes.md` | none | Each question answered with the command run and its output |
| 1 | Skeleton | Repo, `plugin.json` with the explicit skills list, `marketplace.json`, `LICENSES/`, README, branch protection on main | 0 | `claude plugin validate . --strict` passes; `/plugin install` works; a direct push to main is rejected |
| 2 | Copied skills | Matt's 8 skills and ponytail's `SKILL.md` at pinned commits, `VENDORED.md`, the three patches, `agents/` subfolders dropped | 1 | A reference-lint script finds no mention of an unselected skill or the issue tracker; `/context` shows 6 skill descriptions |
| 3 | Check contract and hooks | `run-check.sh`, `check.python`, `hooks.json` (Stop limited to ticket worktrees with onFailure block, post-edit, scope guard, output log, read guard), deny rules including gh pr merge | 1 | Fixture repo: a type error blocks the stop with one terse line; a clean repo passes with no output; a repo without `./check` is untouched; the failure reaches Claude on stderr; a crashing run-check.sh still blocks; no check runs outside ticket worktrees; a lockfile read is refused and a whole read of a large file is sent to a line range; an edit outside May edit is blocked; gh pr merge is denied |
| 4 | Agents | `reviewer.md` (Read, Grep, Glob) | 1 | The reviewer's edit attempt is refused |
| 5 | Repo setup | `/code:setup-workflow` and all templates with new-repo and existing-repo modes, the Python skeleton, Codex prerequisite checks | 3 | An empty repo gets the expected tree and passes ./check full at once; on an existing repo git shows only added workflow files; a second run changes nothing |
| 6 | Tickets | `/code:tickets` with the template, glossary terms, builder field, "May edit" and "Must not touch" | 2, 5 | A ticket-lint script passes on tickets made from a sample spec |
| 7 | Build | `/code:build`: data shape, `tdd` and `ponytail`, scope check, cross-vendor review routing, cw start, cw clean, the worktree edit guard, sandbox settings for build sessions, `pr` | 3, 4, 5, 6 | Toy repo: one Claude ticket and one Codex ticket each end in a PR with failing-then-passing test evidence, built in their own worktrees; cw clean removes each worktree only after its PR merges |
| 8 | Status | `cw status`, `cw watch`, status-line script, `notify-send`, stall detection | 3, 7 | Two tickets in parallel worktrees show as separate rows with the right phases; a killed session shows `stalled` |
| 9 | Dogfood | One real small project run through the whole flow, then `/code:retro` | 8 | `/usage` and the retro findings recorded; every finding turned into a ticket or rejected with a reason; the retro checks whether the read guard, output trimming and the copied generic skills earn their cost |

Phases 2, 3 and 4 can run in parallel once phase 1 is done.

Built locally on Omarchy in `/home/kausthuba-belagod/Projects/coding-workflow`, published as `Aragami007/coding-workflow` under the MIT licence. The `cw` command (`cw start`, `cw clean`, `cw watch`, `cw status`) is the plugin's own script, kept short because it is typed often.

Deferred to version 1.1: `/code:hillclimb` (double baseline, Explain the Number) and the TypeScript skeleton.

### Phase 0 questions

- [ ] Can a skill trigger `/codex:review` and `/codex:rescue` itself, or must it spawn the `codex:codex-rescue` agent?
- [ ] Does Codex edit inside the calling session's worktree, and how does it sandbox `rescue` edits there?
- [ ] Can a script read Codex job state without Claude, for the dashboard?
- [ ] Which fields do hooks receive (session ID, working directory)? (Exit code 2, stderr and the 8-block cap are already documented.)
- [ ] Do plugin agents and hooks load alongside the Codex plugin's own Stop hook without conflict?

* [ ] Does `/sandbox` confine Codex, launched through the plugin, to the worktree, while Codex can still reach OpenAI and write `~/.codex`?

### Build conventions

- Scripts in Python's standard library or Bash, with no runtime dependencies.
- Every script that changes files can run twice with the same result.
- Each phase lands as one PR using the `pr` template.
- Always-loaded budget checked at phases 2 and 9: about 30 lines of `AGENTS.md` plus 6 skill descriptions.

## Known gaps

- **A ticket stacks on one unmerged blocker at most.** With several blockers, `cw start` waits until all but one have merged; `cw restack` follows the blocker whose branch the PR targets.
- **Stacked tickets assume the blocker merges with a merge commit.** After a squash or rebase merge, rebase the dependent ticket onto main before its next Stop, or the review base includes the blocker's commits.
- **Codex reviews run at the companion's default reasoning effort.** `codex-companion.mjs` (1.0.6) takes `--effort` on `task` only; `review` and `adversarial-review` take `--model` and no effort option, and an unknown `--effort` joins the focus text. `--model` takes a model name, not `low|medium|high`, so an effort setting cannot map to it. So `cw review` sets no effort and no model (ticket 040).
- **Codex runs outside the sandbox.** A Codex build is `cw codex NNN` (the companion's background task, then a wait), so no session words the companion call itself. `cw codex` and `codex-companion.mjs` are in `excludedCommands` because `allowWrite` cannot open `~/.claude/plugins/data`, where the Codex plugin keeps job state. Scope for Codex-built tickets relies on the Stop-hook backstop (`git diff` against the derived review base), and nothing stops Codex reading `.env`.
