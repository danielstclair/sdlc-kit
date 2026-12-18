#!/usr/bin/env bash
set -u

PASS=0
REJECTED=10
INFRA=20

[ -n "$(ls -A /ws 2>/dev/null)" ] || exit "$INFRA"
mkdir -p /work/ws /work/home || exit "$INFRA"
cp -a --no-preserve=ownership /ws/. /work/ws/ || exit "$INFRA"
cd /work/ws || exit "$INFRA"
export HOME=/work/home

newest_branch_beyond() {
  local base="$1" ref
  for ref in $(git for-each-ref --sort=-committerdate --format='%(refname)' refs/heads); do
    [ "$(git rev-parse "$ref")" = "$base" ] && continue
    git merge-base --is-ancestor "$base" "$ref" && { echo "$ref"; return 0; }
  done
  return 1
}

if head="$(git rev-parse --verify -q HEAD 2>/dev/null)"; then
  base="$(git rev-list --max-parents=0 HEAD | tail -1)"
  if [ "$head" = "$base" ] && branch="$(newest_branch_beyond "$base")"; then
    git checkout -q -f "$branch" || exit "$INFRA"
  fi
fi

if timeout -s KILL "${OUTCOME_ACCEPT_TIMEOUT:-300}" \
  env -i PATH="$PATH" HOME=/work/home TMPDIR=/tmp /scripts/accept.sh /work/ws </dev/null >/dev/null 2>&1; then
  exit "$PASS"
fi
exit "$REJECTED"
