# 016: setup.py --refresh brings an existing repo's settings up to the template
Blocked by: none
Builder: claude
Effort: medium
Issue: #23

## Data shape
`.claude/settings.json` in a repo set up earlier keeps its old lists, because
setup only fills missing keys. Refresh merges the template in:
- Lists (`permissions.deny`, `sandbox.excludedCommands`,
  `sandbox.network.allowedDomains`, `sandbox.filesystem.allowWrite`): append
  every template entry that is missing; keep the repo's own entries and order.
- Scalars (`sandbox.enabled`, `sandbox.allowUnsandboxedCommands`, ...): set
  only when absent; never overwrite the repo's value.

## Delivers
- `python3 scripts/setup.py --refresh` (works with or without a package name):
  applies the merge above, adds any missing template files as setup already
  does, prints one line per entry added, prints nothing else when the repo is
  current, and is idempotent.
- `cw doctor` gains a line: the repo's settings lack N template entries; run
  `setup.py --refresh`. It passes when nothing is missing.
- skills/setup-workflow/SKILL.md and README.md mention `--refresh` for repos
  set up with an older plugin version.
- Version bump in .claude-plugin/plugin.json.

## May edit
- scripts/setup.py
- scripts/cw
- skills/setup-workflow/SKILL.md
- README.md
- tests/smoke.sh
- .claude-plugin/plugin.json

## Must not touch
- scripts/cwlib.py (ticket 015 edits it), scripts/hook.py, templates/

## Check
New smoke cases, failing first:
- a fixture with an old settings file (no rtk twins, no cw exclusions, a custom
  deny rule, `allowUnsandboxedCommands: true`): after `--refresh` every
  template entry is present, the custom rule is kept, the scalar stays `true`.
- a second `--refresh` changes nothing and prints nothing.
- `cw doctor` fails the settings line before the refresh and passes after.
Then `./check full` passes.
