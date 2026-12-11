# 021: e2e real stops itself after a time limit
Blocked by: none
Builder: claude
Effort: medium
Issue: #35

## Data shape
tests/e2e.sh has no time limit. The first `e2e real` hang ran 30+ minutes,
and the last passing run needed an outside `timeout 900`. The limit is one
number in seconds: `E2E_TIMEOUT`, default 1200, covering `cw start 001`.

## Delivers
- The `cw start 001` call in the real stage runs under the limit. When it
  runs out, the run:
  - stops the headless claude and every process under it (no claude, node,
    uv or hook.py left with the fixture path in its arguments);
  - keeps the fixture and prints `e2e real: FAIL timed out after <N>s
    (fixture kept: <dir>)`, then the same claude stderr and start.out tails
    as any other failure;
  - exits non-zero.
- Ctrl-C and TERM keep today's behaviour.
- The stub stage gets a case that drives the same limit with a stub claude
  that sleeps past a short `E2E_TIMEOUT`, so the timeout path is tested
  without a real claude.

## May edit
- tests/e2e.sh

## Must not touch
- scripts/, templates/, tests/smoke.sh

## Check
- `bash tests/e2e.sh stub` passes, including the new timeout case (failing
  first).
- `./check full` passes.
