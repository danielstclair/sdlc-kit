#!/usr/bin/env bash
# watch-ci.sh <owner/repo> <pr> — waits for merge (queue or direct), then for every workflow run on the merge commit.
# Prints KEY=VALUE lines; the last RESULT= line is the outcome.
# Exit: 0 deployed · 10 merge queue failed / PR closed · 20 post-merge run failed · 30 timeout
#       40 no post-merge runs (ACTIONS=disabled: Actions is off for the repo or every workflow is disabled, so no grace wait)
#       50 gh kept failing (RESULT=error)
set -euo pipefail
trap 'echo "RESULT=error"; exit 50' ERR

REPO=$1
PR=$2
INTERVAL=${INTERVAL:-30}
TIMEOUT=${TIMEOUT:-5400}
NO_RUNS_GRACE=${NO_RUNS_GRACE:-300}
deadline=$(( $(date +%s) + TIMEOUT ))
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
OUT_OF_QUEUE_POLLS_TO_FAIL=2
OWNER=${REPO%/*}
NAME=${REPO#*/}

# A network blip mid-watch must not end a 90-minute wait.
gh() { local _; for _ in 1 2 3 4; do command gh "$@" && return; sleep "${RETRY_SLEEP:-10}"; done; command gh "$@"; }

tick() {
  [ "$(date +%s)" -lt "$deadline" ] || { echo "RESULT=timeout"; exit 30; }
  sleep "$INTERVAL"
}

field() { jq -r ".$1" <<<"$2"; }

base=$(gh pr view "$PR" --repo "$REPO" --json baseRefName --jq .baseRefName)
queue=$(gh api graphql \
  -f query='query($o:String!,$n:String!,$b:String!){repository(owner:$o,name:$n){mergeQueue(branch:$b){id}}}' \
  -f o="$OWNER" -f n="$NAME" -f b="$base" \
  --jq '.data.repository.mergeQueue.id // empty')

polls_out_of_queue=0
while :; do
  read -r state entry < <(gh api graphql \
    -f query='query($o:String!,$n:String!,$p:Int!){repository(owner:$o,name:$n){pullRequest(number:$p){state mergeQueueEntry{id}}}}' \
    -f o="$OWNER" -f n="$NAME" -F p="$PR" \
    --jq '.data.repository.pullRequest | "\(.state) \(.mergeQueueEntry.id // "none")"')
  [ "$state" = MERGED ] && break
  [ "$state" = CLOSED ] && { echo "RESULT=closed"; exit 10; }
  if [ -n "$queue" ] && [ "$entry" = none ]; then polls_out_of_queue=$((polls_out_of_queue + 1)); else polls_out_of_queue=0; fi
  if [ "$polls_out_of_queue" -ge "$OUT_OF_QUEUE_POLLS_TO_FAIL" ]; then
    mq=$(gh run list --repo "$REPO" --event merge_group --limit 100 \
           --json databaseId,headBranch,url,createdAt \
           --jq "[.[] | select((.headBranch | test(\"/pr-$PR-\")) and .createdAt >= \"$started\")] | sort_by(.createdAt) | last // empty")
    if [ -n "$mq" ]; then
      echo "RUN_ID=$(field databaseId "$mq")"
      echo "RUN_URL=$(field url "$mq")"
    fi
    echo "RESULT=mq_failed"
    exit 10
  fi
  tick
done

read -r SHA BASE < <(gh pr view "$PR" --repo "$REPO" --json mergeCommit,baseRefName --jq '"\(.mergeCommit.oid) \(.baseRefName)"')
echo "MERGE_SHA=$SHA"
echo "BASE=$BASE"

read -r wf_total wf_active < <(command gh api "repos/$REPO/actions/workflows?per_page=100" --jq '"\(.total_count) \([.workflows[] | select(.state == "active")] | length)"') || { wf_total=0; wf_active=0; }
actions_enabled=$(command gh api "repos/$REPO/actions/permissions" --jq .enabled 2>/dev/null) || actions_enabled=true
if [ "$actions_enabled" = false ] || { [ "$wf_total" -gt 0 ] && [ "$wf_active" -eq 0 ]; }; then
  echo "ACTIONS=disabled"
  echo "RESULT=no_runs"
  exit 40
fi

merged_at=$(date +%s)
while :; do
  runs=$(gh run list --repo "$REPO" --branch "$BASE" --commit "$SHA" --event push --limit 50 \
           --json databaseId,workflowName,status,conclusion,url,updatedAt,createdAt)
  count=$(jq length <<<"$runs")
  if [ "$count" -eq 0 ] && [ $(( $(date +%s) - merged_at )) -gt "$NO_RUNS_GRACE" ]; then
    echo "RESULT=no_runs"
    exit 40
  fi
  [ "$count" -gt 0 ] && [ "$(jq '[.[] | select(.status != "completed")] | length' <<<"$runs")" -eq 0 ] && break
  tick
done

# Concurrency groups cancel a pending run when a newer merge lands; the newer run ships our commit too.
for wf in $(jq -r '[.[] | select(.conclusion == "cancelled") | .workflowName] | unique | .[] | @base64' <<<"$runs"); do
  wf=$(base64 --decode <<<"$wf")
  ours=$(jq -r --arg wf "$wf" '[.[] | select(.workflowName == $wf) | .createdAt] | max' <<<"$runs")
  echo "OVERLAP=1"
  while :; do
    newer=$(gh run list --repo "$REPO" --branch "$BASE" --event push --workflow "$wf" --limit 10 \
              --json databaseId,status,conclusion,url,updatedAt,headSha,createdAt \
              --jq "[.[] | select(.conclusion != \"cancelled\" and .createdAt > \"$ours\")][0] // empty")
    [ -n "$newer" ] && [ "$(field status "$newer")" = completed ] && break
    tick
  done
  echo "DEPLOYED_SHA=$(field headSha "$newer")"
  runs=$(jq --arg wf "$wf" --argjson n "$newer" 'map(select(.workflowName != $wf)) + [$n + {workflowName: $wf}]' <<<"$runs")
done

failed=$(jq -c '[.[] | select(.conclusion != "success" and .conclusion != "skipped" and .conclusion != "neutral")][0] // empty' <<<"$runs")
jq -r '.[] | "RUN=\(.workflowName)|\(.conclusion)|\(.url)"' <<<"$runs"
if [ -n "$failed" ]; then
  echo "RUN_ID=$(field databaseId "$failed")"
  echo "RUN_URL=$(field url "$failed")"
  echo "RESULT=deploy_failed"
  exit 20
fi

echo "T0=$(jq -r 'map(.updatedAt) | max' <<<"$runs")"
echo "RESULT=deployed"
