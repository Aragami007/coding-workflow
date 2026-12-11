# 018: Fresh repos keep passing ./check full when ruff changes its defaults
Blocked by: none
Builder: claude
Effort: medium
Issue: #32

## Data shape
templates/skeleton/python/pyproject.toml lists `ruff` with no version and
no rule list, so the rules a new repo gets change with each ruff release.
ruff 0.17 turned on `I` and `FURB` by default and every new repo failed
`./check full` before its first ticket (docs/spikes.md, "e2e real hung").
The skeleton gets an explicit `[tool.ruff.lint] select = [...]`.

## Delivers
- The skeleton's pyproject.toml has `[tool.ruff.lint] select` with the rule
  set new repos should have (start from ruff's pre-0.17 defaults: `E4`,
  `E7`, `E9`, `F`; add more only if the skeleton's own files pass them).
  `extend-exclude = [".code"]` stays.
- `tests/fresh-repo.sh`: makes a temp dir, `git init`, runs
  `scripts/setup.py demo` with the real `uv` and newest ruff, then runs the
  new repo's `./check full`; prints `fresh-repo: pass` or the check's
  output, exits non-zero on failure, removes the temp dir on pass and keeps
  it on failure.
- .github/workflows/check.yml: a job that installs uv
  (`astral-sh/setup-uv`) and runs `bash tests/fresh-repo.sh`.
- Version bump in .claude-plugin/plugin.json.
- Be ambitious: the job must fail on any future ruff default change that
  breaks the skeleton, not only on the 0.17 one.

## May edit
- templates/skeleton/python/pyproject.toml
- tests/fresh-repo.sh
- tests/smoke.sh
- .github/workflows/check.yml
- .claude-plugin/plugin.json

## Must not touch
- scripts/setup.py (ticket 020 edits it)
- templates/check.python, templates/ci/check.yml
- tests/e2e.sh (ticket 021 edits it)

## Check
- Failing first: with `select` removed, `bash tests/fresh-repo.sh` fails
  under ruff 0.17 (show the output in the PR).
- `bash tests/fresh-repo.sh` passes; `./check full` passes.
- A smoke case asserts the skeleton has a non-empty `tool.ruff.lint.select`.
