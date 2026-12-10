# 002: fix trim hook
Blocked by: none
Builder: claude
Issue: #8
## Data shape
Wrapped Bash commands always print `[exit <rc>]`; output of 30 lines or fewer prints in full; longer output prints error lines, the tail and the log path.
## Delivers
- Pass and fail both show an exit line.
- A 31-line output is trimmed, a 30-line output is not.
- Excluded commands stay unwrapped.
## May edit
- scripts/hook.py
- tests/smoke.sh
## Must not touch
- vendored skills
## Check
bash tests/smoke.sh
