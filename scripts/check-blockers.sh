#!/usr/bin/env bash
# check-blockers.sh <head-ref>: every blocker ticket must have a PR merged into main.
[[ ${1:-} =~ ^ticket/([0-9]{3})$ ]] || exit 0
tickets=(docs/tickets/"${BASH_REMATCH[1]}"-*.md)
[ -f "${tickets[0]}" ] || exit 0
line=$(sed -n '/^Blocked by:/ {p;q;}' "${tickets[0]}") || exit 1
blockers=$(grep -oE '#[0-9]+' <<<"$line") || exit 0

status=0
for blocker in $blockers; do
  if merged=$(gh pr list --head "ticket/${blocker#\#}" --base main --state merged --json number) &&
     python3 -c 'import json, sys; prs = json.load(sys.stdin); sys.exit(not (isinstance(prs, list) and prs))' <<<"$merged" 2>/dev/null; then
    continue
  fi
  echo "blocker $blocker not merged into main"
  status=1
done
exit "$status"
