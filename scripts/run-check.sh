#!/usr/bin/env bash
# run-check.sh fast|full [changed-file]: runs the repo's ./check; silent no-op when absent.
# Silent on pass; terse on fail (stderr, exit 2).
[ -x ./check ] || exit 0
out=$(./check "$@" 2>&1); rc=$?
[ $rc -eq 0 ] && exit 0
echo "$out" | head -n 20 >&2
exit 2
