# 011: Tickets skill calls cw the sandbox-excluded way, enforced by lint
Blocked by: none
Builder: claude
Effort: medium
Issue: #12
## Data shape
Skill text: every `cw pr`, `cw review` and `cw issues` call is written
`python3 "${CLAUDE_PLUGIN_ROOT}/scripts/cw" <sub> ...`.
## Delivers
- skills/tickets/SKILL.md steps 2 and 4 use that form.
- A smoke check fails when any skills/*/SKILL.md line invokes `cw pr`,
  `cw review` or `cw issues` without the `python3 "…/scripts/cw"` form;
  include a fixture line that must fail and one that must pass.
- Version bump in .claude-plugin/plugin.json.
## May edit
- skills/tickets/SKILL.md
- tests/smoke.sh
- .claude-plugin/plugin.json
## Must not touch
- other skills, scripts/
## Check
bash tests/smoke.sh exits 0 and includes the new lint case
