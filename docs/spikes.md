# Phase 0 spikes

Status: **not yet run.** Each answer needs the command run and its output pasted here. Nothing below is assumed true.
The implementation makes these assumptions; each is the first thing to check if a hook or `cw` misbehaves.

| # | Question | Assumption built in | Command to verify |
| --- | --- | --- | --- |
| 1 | Can a skill trigger `/codex:review` and `/codex:rescue`, or must it spawn `codex:codex-rescue`? | `build` writes the slash commands | run `/code:build` on a toy ticket |
| 2 | Does Codex edit inside the calling session's worktree? | yes (cwd inherited) | `git -C .worktrees/ticket-N status` after a `rescue` |
| 3 | Can a script read Codex job state without Claude? | not used; `cw` stores `codex_job` only | `codex --help` |
| 4 | Hook input fields | `cwd`, `tool_input.file_path`, `tool_input.command` | add `cat > /tmp/hook.json` as a hook |
| 5 | Plugin hooks coexist with the Codex plugin's Stop hook | yes | install both, end a turn |
| 6 | `/sandbox` confines Codex to the worktree but allows OpenAI and `~/.codex` | untested | see `/sandbox` |
