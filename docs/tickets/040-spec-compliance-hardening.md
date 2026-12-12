# 040: Spec-compliance hardening and a single review call
Blocked by: #032
Builder: claude
Effort: high
Issue: #86
Spec: docs/specs/merge-queue.md

## Data shape
Ticket 030's last Codex review (2026-12-12) left findings that cannot make CI
wrongly pass in normal use, but must be closed before ticket 033 lets
auto-merge trust the `spec-compliance` gate. The user chose to merge 030 and
fix these here.

## Delivers
Each with a test that fails first:
- **One review, not two.** For a Claude build, `cw review NNN` makes a single
  Codex call (`adversarial-review --json`) whose focus asks for both the code
  review (correctness, naming against `GLOSSARY.md`, scope against the
  ticket) and the spec-compliance verdict against the ticket and its spec.
  It prints the findings in readable form, as the plain review did, and reads
  the verdict from the same output. The separate plain `review` run is gone.
  The user's `--adversarial FOCUS` is added to that one focus. The Claude
  path (Codex build) is already one call and stays so. Same safety, half the
  Codex time and quota per review.
- `cw pr` pushes exactly the commit it validated
  (`git push origin <validated sha>:refs/heads/ticket/NNN`), never the moving
  branch ref; a commit that lands meanwhile makes it refuse.
- `cw pr` and `cw review` take a per-ticket lock (a lock file in the state
  dir), so a `cw pr` can never write back a pass that a concurrent
  `cw review` just replaced with a fail; the writer re-reads the recorded
  verdict under the lock.
- `scripts/check-spec-compliance.sh` hashes the head and base it is given,
  not `HEAD`.
- `cw review` refuses unless the worktree has `ticket/NNN` checked out.
- The fingerprint splits patch records on LF only (CR bytes kept), so an edit
  after a bare CR is never mistaken for a header.
- A mode-only change to `.claude-plugin/plugin.json` keeps its fingerprint
  across a version bump (path and mode headers kept, `---`/`+++` dropped when
  the masked contents match).
- Path quoting is pinned (`-c core.quotePath=true`) for every fingerprint
  diff, so a local `core.quotePath=false` cannot change it.
- The Claude review prompt uses Git's binary-safe patch output (binary files
  shown as `Binary files differ`), separate from the fingerprint's `--text`
  diff, so a PNG no longer crashes it.
- A first verdict on a PR whose state predates `pr_body_core` replaces only
  the `Spec compliance:` line in the live body, never the whole body.
- A fallback fail reason for a ticket without `Spec:` says the review used the
  ticket alone.

## May edit
- docs/design.md
- scripts/cw
- scripts/cwlib.py
- scripts/check-spec-compliance.sh
- skills/build/SKILL.md
- GLOSSARY.md
- docs/specs/merge-queue.md
- docs/spikes.md
- tests/smoke.sh
- tests/e2e.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- scripts/hook.py, templates/settings.json.
- Any `deny` rule.

## Check
- `bash tests/smoke.sh` has no FAIL lines; one new case per Delivers item,
  each failing before its fix.
  For the single review: the stub companion is called once per `cw review`
  of a Claude build (never `review` then `adversarial-review`), its findings
  are printed, and its verdict is recorded.
- `bash tests/e2e.sh stub` passes.
