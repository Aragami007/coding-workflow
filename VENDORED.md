# Vendored skills

No git history was available locally, so sources are pinned by installed version.

| Skill | Source | Version |
| --- | --- | --- |
| grill-with-docs, grilling, domain-modeling, to-spec, tdd, pr, retro, writing-for-agents | https://github.com/mattpocock/skills | mattpocock-skills 1.3.2 |
| ponytail (`SKILL.md` only) | https://github.com/DietrichGebert/ponytail | 5.3.3 |

Patches:
- **to-spec:** writes `docs/specs/<feature>.md`; no tracker or labels.
- **tdd:** reviewer and `ponytail` replace `codebase-design` and `code-review`.
- **to-spec, grill-with-docs, retro:** last line is a `Next:` pointer (`/code:tickets` in a new session; `/code:to-spec` in this session; turn accepted findings into tickets with `/code:tickets`).
- **retro:** step 5 saves findings to `docs/retro/YYYY-MM-DD.md` (append `## Retro <n>` on a repeat day; each finding has `Outcome: open`; no commit).
- **All:** `agents/` subfolders dropped.

Licences: `LICENSES/`. Re-copy upstream only on purpose, then rerun `scripts/lint-references.py`.
