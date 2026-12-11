---
name: setup-workflow
description: One-time repo setup for the code workflow (AGENTS.md, check, settings, templates). Typed once per repo.
disable-model-invocation: true
---
Run, from the repo root:

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/setup.py [package]
```

`package` defaults to the folder name (lowercased, non-alphanumerics to `_`); it names `src/<package>/`, `tests/<package>/` and the pyproject. It also adds `.github/workflows/check.yml` and `.code/lint-tickets.py`. It detects the mode (new repo gets a Python skeleton; existing repo gets workflow files only), never overwrites an existing file, and is safe to rerun. Then:

1. Show the user its output (files added, Codex checks).
2. For an existing repo, open `./check` and adjust it to the tools the repo already uses.
3. Tell the user the manual steps that remain: GitHub branch protection on `main` (PR required, no force-push), `/sandbox` on for build sessions, and the `cw` shim on their PATH (copy it, do not link it: `install -m755 ${CLAUDE_PLUGIN_ROOT}/scripts/cw-shim ~/.local/bin/cw`), then `cw doctor` run by the user outside the sandbox. After the first PR, add the `validate` check to branch protection.

Next: `/code:grill-with-docs` in a session started with `claude --model opus`.
