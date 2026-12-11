# 030: Spec-compliance verdict, fingerprint and `spec-compliance` check
Blocked by: none
Builder: claude
Effort: high
Issue: #67
Spec: docs/specs/merge-queue.md

## Data shape
**Spec compliance**: the reviewer's verdict that a ticket's diff does what
its ticket's Delivers, May edit and Check say, and what its Spec says. The
reviewer ends with one final line, `spec: pass` or `spec: fail: <reasons>`.

**Fingerprint**: a hash of the ticket's own diff against its Review base (three
lines of context, no hunk line numbers, so whitespace and a moved hunk change
it; `git patch-id` ignores both), leaving out the top-level `version` of
`.claude-plugin/plugin.json`. For a PR into `main` the Review base is
`merge-base(origin/main, HEAD)`; for a stacked PR it is the merge-base with
the PR's base branch, so a restack keeps the same fingerprint. Merging
`main` in, or setting the version again, keeps it, unless `main` changed
lines within three lines of a hunk of the ticket (then the verdict is stale: a
new review). Any change to the ticket's own code changes it.

A ticket names its spec in a new header line, `Spec: docs/specs/<f>.md`,
under `Effort:`. A ticket with no `Spec:` line is checked against the
ticket alone, and a fail verdict says so in its reasons.

The PR body carries one line, written by `cw`, never by the session:
`Spec compliance: pass <fingerprint>` or `Spec compliance: fail: <reasons>`.

## Delivers
- `templates/ticket.md` and `skills/tickets/SKILL.md` get the `Spec:`
  line; `/code:tickets` writes it.
- `scripts/lint-tickets.py` requires `Spec:` on a new ticket, meaning one
  with no `Issue:` line yet (tickets 005–028 all have one and still pass).
  A `Spec:` line must name an existing file.
- One fingerprint function in `scripts/cwlib.py`. `cw review`, `cw pr` and
  the check script all call it.
- `cw review NNN` (Claude built): after the plain review, run a
  spec-compliance pass through the Codex companion, in the form that takes a
  focus text. The focus names the ticket file and its spec and requires the
  final line. `cw` parses that line, computes the fingerprint, and records
  verdict, reasons and fingerprint in the state file. A missing or
  unparsable final line counts as fail.
- `agents/reviewer.md` (Codex built): the agent does the same check and ends
  its report with the same final line. `cw review NNN` runs it as a headless
  Claude, reads that line itself and records it like the above. No option of
  `cw review` takes a verdict, and `cw status set` refuses every `spec_*`
  key, so no caller can hand `cw` a verdict. For either vendor, `cw review`
  records nothing when the branch tip moved during the review.
- A fail verdict also replaces the `Spec compliance:` line of the ticket's
  open PR at once. If that update fails (`gh pr list`, reading or writing the
  body), the fail stays recorded and `cw review` exits non-zero with a retry
  message.
- `cw pr NNN` puts the `Spec compliance:` line into the PR body from the
  state file, and replaces an older one. The fingerprint is recomputed at PR
  time; if it differs from the recorded one, `cw pr` refuses and says the
  review is stale.
- A fail verdict sets `phase=fixing`. The review has its own counter of 2
  fix attempts, apart from the CI counter. After 2 failed attempts:
  `phase=blocked-review` and the build stops. `skills/build/SKILL.md` step 6
  says this.
- `scripts/check-spec-compliance.sh` (standalone, like
  `check-version.sh`): on a `ticket/*` head it recomputes the fingerprint
  and requires the PR body line `Spec compliance: pass <fingerprint>` with the
  same value; on any other head it passes. It takes the head ref, the base
  ref and the PR body (file or stdin) as inputs, so smoke runs it with no
  GitHub.
- `.github/workflows/ci.yml`: a job with id `spec-compliance` that calls the
  script. This ticket owns the `on:` block: `pull_request` with types
  `opened`, `synchronize`, `reopened`, `edited` and `labeled`.
- `GLOSSARY.md`: entries for Spec compliance and Fingerprint.

Edge cases, one by one: missing body line; wrong fingerprint; a code change
after the verdict; a merge of `main` after the verdict (still passes); a
version change after the verdict (still passes); a stacked PR after restack
(same fingerprint); a non-ticket head (passes); a ticket with no `Spec:`
line.

## Not in this ticket
- The gates run main's copy of the checker: ticket 033. Until then the job
  runs `check-spec-compliance.sh` from the PR head.
- Retargeting a stacked PR to `main` before its blocker merges: ticket 032
  (`cw sync` / restack).
- Known limit: an edit moved between two blocks with identical 3-line context
  keeps its fingerprint. It is listed in the PR's Merge Danger only:
  `docs/spikes.md` is outside May edit.

## May edit
- scripts/cw
- scripts/cwlib.py
- scripts/check-spec-compliance.sh
- scripts/lint-tickets.py
- agents/reviewer.md
- templates/ticket.md
- skills/tickets/SKILL.md
- skills/build/SKILL.md
- .github/workflows/ci.yml
- GLOSSARY.md
- tests/smoke.sh
- tests/e2e.sh
- .claude-plugin/plugin.json (version bump)

## Must not touch
- `scripts/check-version.sh` and the `version` job (ticket 029).
- `scripts/hook.py`, `templates/settings.json`.
- Any `deny` rule.

## Check
- `bash tests/smoke.sh` has no FAIL lines. New cases, failing first, running
  `check-spec-compliance.sh` directly: pass on a match; fail on a missing
  line, on a wrong fingerprint and on a code change after the verdict; pass
  after a merge of `main` and after a version change; pass on a non-ticket
  head; same fingerprint after a restack. Also: lint requires `Spec:` on a
  ticket with no `Issue:` line and passes every existing ticket; `cw pr`
  writes and replaces the body line; a stale fingerprint makes `cw pr`
  refuse.
- `bash tests/e2e.sh stub`: a ticket whose stub reviewer says `spec: fail`
  goes to `fixing`, then stops at `blocked-review` after 2 fix attempts, and
  its PR never gets a pass line.
- `bash scripts/validate.sh` and `./check full` pass.
