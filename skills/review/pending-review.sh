#!/usr/bin/env bash
# Usage: pending-review.sh owner/repo N < comments.json   ([{path, line, body}])
# Opens a pending (unsubmitted) GitHub review on the PR, visible only to the caller until they submit it.
# Comments on lines outside the diff's hunks go in the review body instead, because GitHub rejects them.
# Exit 0: posted, or nothing to post. Exit 3: the caller already has a pending review on the PR. Other: failed.
set -euo pipefail

repo=${1:?usage: pending-review.sh owner/repo N < comments.json}
n=${2:?usage: pending-review.sh owner/repo N < comments.json}
comments=$(cat)
if [ -z "$comments" ] || [ "$(jq length <<<"$comments")" -eq 0 ]; then
  echo "nothing to comment"
  exit 0
fi

me=$(gh api user --jq .login)
existing=$(gh api "repos/$repo/pulls/$n/reviews" --paginate \
  --jq "map(select(.state == \"PENDING\" and .user.login == \"$me\")) | .[0].html_url // empty" | head -1)
if [ -n "$existing" ]; then
  echo "skipped: you already have a pending review on $repo#$n ($existing); submit or discard it, then rerun --comment"
  exit 3
fi

head=$(gh pr view "$n" --repo "$repo" --json headRefOid --jq .headRefOid)

# shortcut: octal escapes in quoted (non-ASCII) paths stay escaped, so those files' comments go in the body; decode if it matters.
commentable=$(gh pr diff "$n" --repo "$repo" | awk '
  /^diff --git / { header = 1; next }
  header && /^\+\+\+ / { path = substr($0, 5); sub(/\t$/, "", path); if (path ~ /^"/) { path = substr(path, 2, length(path) - 2); gsub(/\\"/, "\"", path); gsub(/\\\\/, "\\", path) } sub(/^b\//, "", path); next }
  /^@@/ { header = 0; split($3, a, ","); line = substr(a[1], 2) + 0; next }
  header { next }
  /^-/ { next }
  /^[ +]/ && path != "" { printf "%s:%d\n", path, line++ }
' | jq -R . | jq -sc .)

payload=$(jq -n --arg head "$head" --argjson c "$comments" --argjson ok "$commentable" '
  ($c | map(select(("\(.path):\(.line)") as $k | $ok | index($k)))) as $inline
  | ($c - $inline) as $outside
  | {commit_id: $head,
     comments: ($inline | map({path, line, side: "RIGHT", body})),
     body: (if ($outside | length) == 0 then ""
       else "Findings outside the diff:\n\n" + ($outside | map("- `\(.path):\(.line)` \(.body)") | join("\n")) end)}')

url=$(gh api "repos/$repo/pulls/$n/reviews" --method POST --input - --jq .html_url <<<"$payload")
inline=$(jq '.comments | length' <<<"$payload")
echo "pending review: $inline inline, $(($(jq length <<<"$comments") - inline)) in body · $url · read every comment before you submit: the text comes from reviewers that read the PR's code"
