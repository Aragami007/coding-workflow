# Phase 0 spikes

Status: Q4 answered for PreToolUse only; Q1 answered for review only; Q6 partly answered; Q2, Q3 and Q5 still open. Findings from the live runs are below the table.

| # | Question | Assumption built in | Command to verify | Status |
| --- | --- | --- | --- | --- |
| 1 | Can a skill trigger `/codex:review` and `/codex:rescue`, or must it spawn `codex:codex-rescue`? | `build` writes the slash commands | run `/code:build` on a toy ticket | answered for review: `/codex:review` runs headless from a session; `rescue` not tried |
| 2 | Does Codex edit inside the calling session's worktree? | yes (cwd inherited) | `git -C .worktrees/ticket-N status` after a `rescue` | open |
| 3 | Can a script read Codex job state without Claude? | not used; `cw` stores `codex_job` only | `codex --help` | open |
| 4 | Hook input fields | `cwd`, `tool_input.file_path`, `tool_input.command` | add `cat > /tmp/hook.json` as a hook | answered for PreToolUse (probe hook, claude 2.1.341): `cwd`, `tool_name`, `tool_input`, `tool_use_id`, `transcript_path`, `session_id`, `permission_mode`, `effort`. PostToolUse not captured: the probe command was blocked |
| 5 | Plugin hooks coexist with the Codex plugin's Stop hook | yes | install both, end a turn | open |
| 6 | `/sandbox` confines Codex to the worktree but allows OpenAI and `~/.codex` | untested | see `/sandbox` | partly answered: Codex needs `excludedCommands`; `allowWrite` could not open `~/.claude/plugins/data` |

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
