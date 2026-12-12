---
name: setup-workflow
description: One-time repo setup for the code workflow (AGENTS.md, check, settings, templates). Typed once per repo.
disable-model-invocation: true
---
Run, from the repo root:

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/scripts/setup.py [package]
```

`package` defaults to the folder name (lowercased, non-alphanumerics to `_`); it names `src/<package>/`, `tests/<package>/` and the pyproject. It also adds the CI workflows `.github/workflows/check.yml`, `gates.yml` (the `version`, `spec-compliance` and `blockers` gates) and `automerge.yml`, and `.code/` with `lint-tickets.py`, the three gate scripts (`check-version.sh`, `check-spec-compliance.sh`, `check-blockers.sh`) and `cwlib.py` (the gates and `cw` share one fingerprint). It detects the mode (new repo gets a Python skeleton; existing repo gets workflow files only), never overwrites an existing file, and is safe to rerun. Then:

For a repo set up with an older plugin version, run `python3 ${CLAUDE_PLUGIN_ROOT}/scripts/setup.py --refresh`. It appends the template's missing settings entries (deny rules, sandbox lists), sets absent scalars, keeps the repo's own values, overwrites `.code/` files that differ from the plugin's copy (the plugin owns them; no other file is overwritten), prints one line per entry added or file updated, and prints nothing when the repo is current. `cw doctor` says when it is needed.

1. Show the user its output (files added, Codex checks).
2. For an existing repo, open `./check` and adjust it to the tools the repo already uses.
3. Tell the user the manual steps that remain: `cw doctor --fix`, run by the user outside the sandbox once the workflows are pushed to `main` (it allows auto-merge and sets branch protection on `main`: up-to-date branches, every CI job required, no force-push), `/sandbox` on for build sessions, `gh auth login --insecure-storage` once (the sandbox can read gh's token file but not the keyring), and the `cw` shim on their PATH (copy it, do not link it: `install -m755 ${CLAUDE_PLUGIN_ROOT}/scripts/cw-shim ~/.local/bin/cw`), then `cw doctor` run by the user outside the sandbox.

Next: `/code:grill-with-docs` in a session started with `claude --model opus`.
