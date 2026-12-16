#!/usr/bin/env bash
# Zero-token CI helpers for check-pr, provider-agnostic (every check `gh pr checks` sees: GitHub Actions,
# CircleCI, Buildkite, Jenkins, Vercel, ...). Each subcommand is one Bash call;
# no shell functions, loops, or variable assignments in the skill itself.
#   ci.sh wait     <owner/repo> <pr> <head-sha> → none|pass|fail; waits ~60s for checks on that sha to register,
#                                                 then until all complete (skipping/neutral count as pass)
#   ci.sh failed   <owner/repo> <pr>            → one compact JSON line per failing check: name, link, workflow, runId
#   ci.sh feedback <owner/repo> <pr>            → count of open review feedback (threads + CHANGES_REQUESTED + Claude bot verdicts
#                                                 + bot inline comments, e.g. unblocked[bot], with no reply from us)
#   ci.sh sig      <owner/repo> <pr>  < diagnosis → new|seen <n>; records the failure signature (fixable check|kind|first
#                                                 error, digits and hex normalized) under $SDLC_KIT_HOME/ci-sig
#   ci.sh sig-clear <owner/repo> <pr>           → forgets the PR's signatures (the run is finished)
set -uo pipefail
usage() { echo "usage: ci.sh wait <owner/repo> <pr> <head-sha> | failed|feedback|sig|sig-clear <owner/repo> <pr>" >&2; exit 2; }
[ $# -ge 3 ] || usage
cmd=$1 repo=$2 arg=$3

case "$cmd" in
  wait)
    sha=${4:-}
    [ -n "$sha" ] || usage
    # Checks register a few seconds after the push or `gh pr create`: retry for up to ~60s.
    for _ in $(seq 12); do
      runs=$(gh api "repos/$repo/commits/$sha/check-runs" --jq .total_count 2>/dev/null)
      statuses=$(gh api "repos/$repo/commits/$sha/statuses" --jq length 2>/dev/null)
      [ $(( ${runs:-0} + ${statuses:-0} )) -gt 0 ] && break
      sleep "${CI_RUN_ID_POLL:-5}"
    done
    [ $(( ${runs:-0} + ${statuses:-0} )) -gt 0 ] || { echo none; exit 0; }
    # `--watch` can exit early on API hiccups or long runs; loop until nothing is pending.
    # macOS has no `timeout`: give up after CI_GH_MAX_ERRORS consecutive gh failures instead of looping forever.
    errors=0
    until pending=$(gh pr checks "$arg" --repo "$repo" --json bucket --jq 'map(select(.bucket == "pending")) | length' 2>&1) \
      && [ "$pending" = 0 ]; do
      if [[ $pending =~ ^[0-9]+$ ]]; then
        errors=0
        gh pr checks "$arg" --repo "$repo" --watch --interval 30 >/dev/null 2>&1 || sleep "${CI_RUN_ID_POLL:-5}"
      else
        errors=$((errors + 1))
        [ "$errors" -ge "${CI_GH_MAX_ERRORS:-10}" ] && { echo fail; echo "ci.sh: gh pr checks failed $errors times: $pending" >&2; exit 1; }
        sleep "${CI_RUN_ID_POLL:-5}"
      fi
    done
    if [ "$(gh pr checks "$arg" --repo "$repo" --json bucket --jq 'map(select(.bucket == "fail" or .bucket == "cancel")) | length')" = 0 ]; then
      echo pass
    else
      echo fail
    fi
    ;;
  failed)
    gh pr checks "$arg" --repo "$repo" --json name,link,workflow,bucket \
      --jq '.[] | select(.bucket == "fail" or .bucket == "cancel")
        | {name, link, workflow, runId: ((.link | capture("/actions/runs/(?<id>[0-9]+)") | .id) // null)} | tojson'
    ;;
  feedback)
    # Every page of every list; any gh failure exits 1 rather than reading as "0 feedback".
    die() { echo "ci.sh: feedback: $1 failed" >&2; exit 1; }
    threads=$(gh api graphql --paginate \
      -f query='query($o:String!,$n:String!,$p:Int!,$endCursor:String){repository(owner:$o,name:$n){pullRequest(number:$p){reviewThreads(first:100,after:$endCursor){nodes{isResolved} pageInfo{hasNextPage endCursor}}}}}' \
      -f o="${repo%/*}" -f n="${repo#*/}" -F p="$arg" \
      --jq '[.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved == false)] | length' \
      | awk '{ s += $1 } END { print s + 0 }') || die "review threads"
    # A reviewer's latest approve/request-changes/dismiss decides; a later plain comment does not.
    changes=$(gh api "repos/$repo/pulls/$arg/reviews" --paginate | jq -s \
      'add // [] | map(select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED"))
       | group_by(.user.login) | map(last | select(.state == "CHANGES_REQUESTED")) | length') || die "reviews"
    me=$(gh api user --jq .login) || die "user"
    # The Claude PR review bot posts its verdict as an issue comment, not a review.
    claude=$(gh api "repos/$repo/issues/$arg/comments" --paginate | jq -s --arg me "$me" \
      'add // [] | (map(select(.user.login == $me) | .created_at) | max // "") as $replied
       | [.[] | select(.body | startswith("**Claude finished")) | select(.updated_at > $replied)
         | select(.body | test("(?m)^## ") and (test("(?m)^## ✅ Approved\\s*$") | not))] | length') || die "issue comments"
    bots=$(gh api "repos/$repo/pulls/$arg/comments" --paginate | jq -s --arg me "$me" \
      'add // [] | [.[] | select(.user.login == $me) | .in_reply_to_id] as $done
       | [.[] | select(.user.type == "Bot" and .in_reply_to_id == null and (.id | IN($done[]) | not))] | length') || die "review comments"
    echo $((threads + changes + claude + bots))
    ;;
  sig)
    dir="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/ci-sig"
    f="$dir/${repo//\//_}-$arg"
    s=$(jq -r '[.fixable[]? | "\(.check)|\(.kind)|\((.errors // [])[0] // "" | gsub("0x[0-9a-fA-F]+|\\b[0-9a-fA-F]*[0-9][0-9a-fA-F]*\\b"; "N") | gsub("[0-9]+"; "N"))"]
      | sort | join("\n")' | cksum | cut -d' ' -f1) || { echo "ci.sh: diagnosis on stdin is not JSON" >&2; exit 2; }
    mkdir -p "$dir"
    n=$(grep -cx "$s" "$f" 2>/dev/null)
    echo "$s" >> "$f"
    [ "${n:-0}" -gt 0 ] && echo "seen $n" || echo new
    ;;
  sig-clear) rm -f "${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/ci-sig/${repo//\//_}-$arg" ;;
  *) usage ;;
esac
