# coding-workflow plugin
Design: docs/design.md. Terms: GLOSSARY.md. Open questions and live-run findings: docs/spikes.md.
Tests: `bash tests/smoke.sh` (no FAIL lines). `cw run` end to end: `bash tests/sim-run.sh` (real tmux and git, fake gh and claude, about 1.5 minutes; run it as a non-root user). Hooks: `git config core.hooksPath .githooks`.
Release: `cw pr` sets the `.claude-plugin/plugin.json` version (one patch above `origin/main`); the `version` check needs it higher than main's when skills/, hooks/, scripts/ or .claude-plugin/ change. `scripts/validate.sh` runs in CI (the `validate` job); it needs the claude CLI and network, so ticket sessions do not run it.
Vendored skills: VENDORED.md lists patches; run scripts/lint-references.py after re-copying.
After a merge that changes `templates/settings.json` or the files setup copies to `.code/`, refresh this repo in a small PR: `python3 scripts/setup.py --refresh` (`cw doctor` flags it). Ticket sessions cannot: the sandbox protects `.claude/settings.json`.
Build plugin tickets with `cw start NNN`; never edit on main.
