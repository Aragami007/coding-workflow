# 004: plugin guardrails
Blocked by: none
Builder: claude
Issue: #10
## Data shape
The plugin repo runs its own checks in CI and before push, and has a short AGENTS.md.
## Delivers
- CI runs smoke tests, reference lint and the version rule.
- Pre-push also runs `claude plugin validate . --strict` when `claude` exists.
- Version must change only when skills/, hooks/, scripts/ or .claude-plugin/ changed.
- AGENTS.md holds pointers only.
## May edit
- .github/
- .githooks/
- AGENTS.md
- scripts/check-version.sh
## Must not touch
- vendored skills
## Check
bash tests/smoke.sh and a green CI run
