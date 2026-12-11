# 020: setup.py --refresh updates the plugin's own .code/ files
Blocked by: #018
Builder: claude
Effort: medium
Issue: #34

## Data shape
`put()` in scripts/setup.py skips any file that exists. Files under `.code/`
(today `.code/lint-tickets.py`) are copies of the plugin's own tools, not the
repo's, so a repo set up earlier keeps an old copy. After the ruff 0.17 fix,
such repos still fail `./check full` (docs/spikes.md).

## Delivers
- With `--refresh`, every plugin-owned file under `.code/` whose content
  differs from the plugin's copy is overwritten, keeping its mode, and
  `--refresh` prints one line per file updated.
- Edge cases, one by one:
  - `.code/` file identical to the plugin's: not touched, nothing printed.
  - `.code/` file missing: added, as setup does today.
  - `.code/` file edited by the repo: overwritten (the plugin owns it).
  - Files outside `.code/`: never overwritten, with or without `--refresh`.
  - Setup without `--refresh` keeps today's behaviour: adds only.
  - A second `--refresh` prints nothing and changes nothing.
- The module docstring and skills/setup-workflow/SKILL.md say `--refresh`
  updates `.code/`.
- Version bump in .claude-plugin/plugin.json.

## May edit
- scripts/setup.py
- skills/setup-workflow/SKILL.md
- tests/smoke.sh
- .claude-plugin/plugin.json

## Must not touch
- scripts/lint-tickets.py, scripts/cwlib.py, templates/
- the settings merge in setup.py (ticket 016)

## Check
New smoke cases, failing first:
- a fixture with an old `.code/lint-tickets.py`: after `--refresh` it equals
  scripts/lint-tickets.py and the output names it.
- a second `--refresh` prints nothing; a repo-owned file (e.g. AGENTS.md)
  edited by the fixture is unchanged after `--refresh`.
Then `./check full` passes.
