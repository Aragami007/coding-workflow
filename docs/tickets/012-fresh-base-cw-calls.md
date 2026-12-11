# 012: Fresh base for cw start, enforced cw call form, honest exit codes, no claude CLI in checks
Blocked by: none
Builder: claude
Effort: high
Issue: #19

Fix four defects from the 011 live run. Test-first: each starts with a failing
smoke case. Bump .claude-plugin/plugin.json to 0.2.0-rc5.

## Data shape
- Canonical cw call: a Bash command that is only
  `[rtk ]python3 "<path>/scripts/cw" (pr|review|issues) <args>`, with no shell
  operators (; && || | > < $( `), no variables and no `cd`.

## Delivers
1. cw start uses a fresh base (scripts/cw, scripts/cwlib.py):
   - `git fetch origin` first.
   - Base `main`: fast-forward local main to origin/main when it is behind and
     has no unpushed commits; refuse with a clear message when it has diverged.
   - Stacked tickets: base on the up-to-date `origin/ticket/<blocker>` when it
     exists.
   - Refuse when `docs/tickets/NNN-*.md` does not exist on the chosen base
     commit, naming the base and the missing file.
2. Enforce the canonical cw call (scripts/hook.py, pre-bash, every repo):
   - Any command that invokes `cw pr`, `cw review` or `cw issues` and is not
     canonical is blocked (exit 2) with stderr giving the exact command to run
     on its own, e.g. `python3 "<plugin root>/scripts/cw" review 011`
     (plugin root = this hook's own scripts directory).
   - Canonical calls pass unwrapped, so the sandbox exclusion matches.
3. Honest exit codes (scripts/hook.py, ticket worktrees): a command whose last
   stage pipes into `tail` or `head` is blocked with stderr "Output is already
   trimmed and the exit code reported; run it without the pipe."
4. No claude CLI during checks:
   - .githooks/pre-push skips `claude plugin validate` when `CW_NO_VALIDATE` is
     set; tests/smoke.sh and ./check set it.
   - Find anything else in `./check full` that runs the `claude` CLI and skip it
     the same way. `./check full` must produce no api.anthropic.com or
     datadoghq.com sandbox denials.
5. Skill wording: skills/build/SKILL.md steps 6 and 7 and skills/tickets/SKILL.md
   steps 2 and 4 say "Run it as its own Bash call, exactly as written."
6. docs/spikes.md: record that strict mode allows state-dir writes and
   `git commit` from a ticket worktree; that exclusions match the whole command
   text, so compound commands run sandboxed; and the ENOENT evidence from 011.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/hook.py
- skills/build/SKILL.md
- skills/tickets/SKILL.md
- .githooks/pre-push
- check
- tests/smoke.sh
- docs/spikes.md
- .claude-plugin/plugin.json

## Must not touch
- templates/, other skills, agents/

## Check
New smoke cases, failing first:
- origin/main ahead of local main: cw start bases the worktree on the newer
  commit; local main diverged: cw start refuses; ticket missing on the base:
  cw start refuses naming the file.
- pre-bash blocks `CW=x; python3 "$CW" review 011`,
  `git commit -m a && python3 "/p/scripts/cw" pr 011` and
  `cd x && python3 "/p/scripts/cw" issues`, each message containing the
  canonical command; passes `python3 "/p/scripts/cw" review 011` and its rtk
  form unwrapped.
- In a ticket worktree pre-bash blocks `pytest -q | tail -5` and passes
  `pytest -q`.
- pre-push with CW_NO_VALIDATE set does not call `claude` (stub claude on PATH
  that fails if called).
Then ./check full passes.
