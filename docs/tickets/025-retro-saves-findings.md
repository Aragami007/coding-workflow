# 025: Retro saves its findings to `docs/retro/YYYY-MM-DD.md`
Blocked by: none
Builder: claude
Effort: low
Issue: #47

## Data shape
`skills/retro/` is vendored from mattpocock/skills (1.3.2). Its findings
exist only in the session that ran it. A **retro log** is the file
`docs/retro/YYYY-MM-DD.md`, one per day. It holds the findings, then one
outcome per finding: `-> ticket NNN` or `rejected: <one-line reason>`. The
user or `/code:tickets` fills the outcomes in later.

## Delivers
- `skills/retro/SKILL.md` tells the session to save the findings to the
  retro log of today's date, create `docs/retro/` when it is missing, and
  print the file path. It commits nothing.
- A second retro on the same day appends under a new `## Retro <n>` heading.
  It never overwrites the file.
- Each finding is a bullet with a `Outcome:` line, left as `open`.
- The patch is a few lines, kept apart from the upstream text. The `Next:`
  last line stays.
- `VENDORED.md` lists the patch under "Patches".
- `scripts/lint-references.py` passes.

## May edit
- skills/retro/SKILL.md
- VENDORED.md
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/
- skills/to-spec/, skills/grill-with-docs/, skills/tickets/
- tests/

## Check
- `python3 scripts/lint-references.py` and `bash scripts/validate.sh` pass.
- `grep -n "docs/retro" skills/retro/SKILL.md VENDORED.md` finds both files.
