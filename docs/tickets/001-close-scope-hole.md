# 001: close scope hole
Blocked by: none
Builder: claude
Issue: #7
## Data shape
The Stop hook compares every changed file with the ticket's May edit, whatever tool made the change. Settings templates are linted for loose sandbox patterns.
## Delivers
- Changed = `git diff --name-only <start_commit>` plus `git ls-files --others --exclude-standard`.
- Empty untracked dotfiles (sandbox placeholders) are ignored.
- Files outside May edit (plus the ticket file and GLOSSARY.md) block the stop with exit 2 and a terse list.
- The pre-edit guard stays as instant feedback.
- Settings lint: no deny or excluded pattern starts with `*`, no deny pattern is wrapped as `*x*`, every excluded entry has at least two tokens.
## May edit
- scripts/hook.py
- tests/smoke.sh
- templates/settings.json
- CODING_STANDARDS.md
## Must not touch
- vendored skills
## Check
bash tests/smoke.sh
