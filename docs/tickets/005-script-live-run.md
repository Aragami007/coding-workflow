# 005: script live run
Blocked by: #004
Builder: claude
Issue: #11
## Data shape
tests/e2e.sh with two stages. Stage 1 (stub claude, CI-safe): setup.py and cw start plumbing. Stage 2 (real claude, network, before each release): headless /code:build on a toy repo. Due before 0.2.0.
## Delivers
- Stage 1 runs offline and exits 0 on a clean tree.
- Stage 2 builds ticket 001 of a fixture repo and asserts: state file phase and check pass, commit touches only May edit files.
## May edit
- tests/e2e.sh
- .github/workflows/ci.yml
## Must not touch
- vendored skills
## Check
bash tests/e2e.sh stub
