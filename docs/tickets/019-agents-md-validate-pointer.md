# 019: AGENTS.md names the release check CI runs
Blocked by: none
Builder: codex
Effort: medium
Issue: #33

## Data shape
AGENTS.md's Release line says `claude plugin validate . --strict`. That
command always fails on the known "CLAUDE.md at the plugin root" warning
(ticket 013). CI runs `scripts/validate.sh`, which accepts that one warning
and fails on any other.

## Delivers
- AGENTS.md's Release line says `bash scripts/validate.sh` in place of
  `claude plugin validate . --strict`. Nothing else in AGENTS.md changes.

## May edit
- AGENTS.md

## Must not touch
- scripts/validate.sh, CLAUDE.md, .github/

## Check
`grep -q 'bash scripts/validate.sh' AGENTS.md && ! grep -q 'plugin validate . --strict' AGENTS.md`
