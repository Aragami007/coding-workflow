#!/usr/bin/env bash
# check-spec-compliance.sh <head-ref> <base-ref> [body-file|-]: a ticket/* head needs the PR body line
# "Spec compliance: pass <fingerprint>", where the fingerprint is cwlib.fingerprint of <head-ref> against merge-base(base-ref, <head-ref>).
# Any other head passes. The body comes from a file, or from stdin (the default, or "-").
head=${1:?usage: check-spec-compliance.sh <head-ref> <base-ref> [body-file|-]}
base=${2:?usage: check-spec-compliance.sh <head-ref> <base-ref> [body-file|-]}
src=${3:--}
case $head in ticket/*) ;; *) exit 0 ;; esac
if [ "$src" = - ]; then body=$(cat); else body=$(cat "$src") || exit 1; fi
body=$(printf '%s\n' "$body" | tr -d '\r' | sed 's/[[:space:]]*$//')   # a body edited on GitHub has CRLF
# the head and base are the refs given, never the checked-out HEAD; a bare name with no local ref is read as origin/<name>
resolve() { git rev-parse --verify -q "$1^{commit}" 2>/dev/null || git rev-parse --verify -q "origin/$1^{commit}" 2>/dev/null; }
hsha=$(resolve "$head") || { echo "spec-compliance: head $head not found (no local ref, no origin/$head)" >&2; exit 1; }
bsha=$(resolve "$base") || { echo "spec-compliance: base $base not found (no local ref, no origin/$base)" >&2; exit 1; }
mb=$(git merge-base "$bsha" "$hsha") || { echo "spec-compliance: no merge-base of $base and $head" >&2; exit 1; }
fp=$(python3 -c 'import sys;sys.path.insert(0,sys.argv[1]);import cwlib;print(cwlib.fingerprint(".",sys.argv[2],sys.argv[3]))' "$(dirname "$0")" "$mb" "$hsha")
[ -n "$fp" ] || { echo "spec-compliance: $head has no diff against $base; there is nothing to review" >&2; exit 1; }
lines=$(printf '%s\n' "$body" | grep '^Spec compliance:')
[ "$lines" = "Spec compliance: pass $fp" ] && exit 0   # exactly one verdict line, and it is the matching pass
[ "$(printf '%s\n' "$lines" | grep -c .)" -gt 1 ] && { echo "spec-compliance: the PR body has more than one 'Spec compliance:' line; keep the one cw wrote (cw pr rewrites it)" >&2; exit 1; }
line=$lines
case $line in
  "Spec compliance: pass "*) echo "spec-compliance: the PR body has '$line', but the diff is $fp: the review is stale. Run cw review, then cw pr." >&2 ;;
  "Spec compliance: fail"*) echo "spec-compliance: the review failed: ${line#Spec compliance: }" >&2 ;;
  *) echo "spec-compliance: no 'Spec compliance: pass <fingerprint>' line in the PR body (want $fp). Run cw review, then cw pr." >&2 ;;
esac
exit 1
