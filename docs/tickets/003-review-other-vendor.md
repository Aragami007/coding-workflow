# 003: review other vendor
Blocked by: none
Builder: claude
Issue: #9
## Data shape
/code:build stops when the other vendor's review cannot run. Only a user-typed `--same-vendor-review` allows same-vendor review, and it adds a Merge Danger line.
## Delivers
- Step 6 completion: output from the vendor that did not build, or `phase=blocked review` and stop.
- `cw start NNN --same-vendor-review` forwards the flag.
- The PR's Merge Danger names the override.
## May edit
- skills/build/SKILL.md
- scripts/cw
- tests/smoke.sh
## Must not touch
- vendored skills
## Check
bash tests/smoke.sh
