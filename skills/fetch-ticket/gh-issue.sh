#!/usr/bin/env bash
# gh-issue.sh [--parse] <GH-42 | #42 | 42 | owner/repo#42 | issue URL> [repo dir]
# Prints a GitHub issue as compact markdown (key GH-<n>). --parse prints `<owner/repo or -> <n>` without calling gh.
set -euo pipefail

parse=
if [ "${1:-}" = --parse ]; then parse=1; shift; fi
ref="${1:?usage: gh-issue.sh [--parse] <GH-N|#N|N|owner/repo#N|issue URL> [repo dir]}"
dir="${2:-$PWD}"
repo=
num=
if [[ "$ref" =~ ^https://github\.com/([^/]+/[^/]+)/issues/([0-9]+)([/?#].*)?$ ]]; then
  repo="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
elif [[ "$ref" =~ ^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([0-9]+)$ ]]; then
  repo="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
elif [[ "$ref" =~ ^([Gg][Hh]-|#)?([0-9]+)$ ]]; then
  num="${BASH_REMATCH[2]}"
else
  echo "not a GitHub issue ref: $ref" >&2
  exit 2
fi

if [ -n "$parse" ]; then
  echo "${repo:--} $num"
  exit 0
fi

[ -n "$repo" ] || repo="$(cd "$dir" && gh repo view --json nameWithOwner --jq .nameWithOwner)"
gh issue view "$num" --repo "$repo" --json number,title,state,labels,assignees,url,body,comments --jq '
  "# GH-\(.number) \(.title)",
  "Repo: \(.url | split("/")[3:5] | join("/")) · State: \(.state) · URL: \(.url)",
  "Labels: \([.labels[].name] | join(", ") | if . == "" then "-" else . end) · Assignees: \([.assignees[].login] | join(", ") | if . == "" then "-" else . end)",
  "",
  (.body // ""),
  (if (.comments | length) > 0 then
    "\n## Comments (last 20, each cut to 500 chars)",
    (.comments[-20:][] | "- \(.author.login) \(.createdAt[:10]): \(.body | gsub("\\s+"; " ") | .[:500])")
  else empty end)'
