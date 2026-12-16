#!/usr/bin/env bash
# merge.sh <owner/repo> <pr> --dry-run | --head <oid>
# Base branch has a merge queue → enqueue. Else merge with the repo's preferred allowed method (squash first).
# --head pins the merge to the commit the precheck approved: GitHub refuses it if the PR moved since.
# Prints MODE=queue|squash|merge|rebase (and POSITION= when queued).
set -euo pipefail

REPO=$1
PR=$2
DRY=${3:-}
HEAD=
if [ "$DRY" = --head ] && [ -n "${4:-}" ]; then HEAD=$4; DRY=
elif [ "$DRY" != --dry-run ]; then echo "usage: merge.sh <owner/repo> <pr> --dry-run | --head <oid>" >&2; exit 2
fi

read -r id base < <(gh pr view "$PR" --repo "$REPO" --json id,baseRefName --jq '"\(.id) \(.baseRefName)"')

queue=$(gh api graphql \
  -f query='query($o:String!,$n:String!,$b:String!){repository(owner:$o,name:$n){mergeQueue(branch:$b){id}}}' \
  -f o="${REPO%/*}" -f n="${REPO#*/}" -f b="$base" \
  --jq '.data.repository.mergeQueue.id // empty')

if [ -n "$queue" ]; then
  echo "MODE=queue"
  [ "$DRY" = --dry-run ] && exit 0
  # gh pr merge --auto fails on repos with allow_auto_merge=false, so enqueue directly.
  gh api graphql \
    -f query='mutation($id:ID!,$head:GitObjectID!){enqueuePullRequest(input:{pullRequestId:$id,expectedHeadOid:$head}){mergeQueueEntry{position}}}' \
    -f id="$id" -f head="$HEAD" --jq '"POSITION=\(.data.enqueuePullRequest.mergeQueueEntry.position)"'
  exit 0
fi

method=$(gh api "repos/$REPO" --jq 'if .allow_squash_merge then "squash" elif .allow_merge_commit then "merge" else "rebase" end')
echo "MODE=$method"
[ "$DRY" = --dry-run ] && exit 0
gh pr merge "$PR" --repo "$REPO" "--$method" --match-head-commit "$HEAD"
