# coding-workflow plugin
Design: docs/design.md. Terms: GLOSSARY.md. Open questions and live-run findings: docs/spikes.md.
Tests: `bash tests/smoke.sh` (no FAIL lines). Hooks: `git config core.hooksPath .githooks`.
Release: bump `.claude-plugin/plugin.json` when skills/, hooks/, scripts/ or .claude-plugin/ change; `bash scripts/validate.sh`.
Vendored skills: VENDORED.md lists patches; run scripts/lint-references.py after re-copying.
Build plugin tickets with `cw start NNN`; never edit on main.
