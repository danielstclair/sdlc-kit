# shellcheck shell=bash
# What an ask's exception for factory runs covers, sourced by run.sh and asked by `asks.sh check … --factory KEY`.
# Only runs the switched-on factory queued count: guard.sh holds those, and no others, to these limits. The run is looked
# up each time, so naming a key grants nothing by itself. `covers` prints why not; for a merge, exit 2 means that `recheck`
# settles it and 3 that a review does.

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

armed_here() {
  [ -f "$G/factory-$1.run" ] && [ "$(sed -n 2p "$G/factory-$1.run")" = "${CLAUDE_CODE_SESSION_ID:-}" ]
}

covers() {
  local key=${1:-} action=${2:-} target=${3:-} head=${4:-} repo
  in_queue "$key" && [ "$(batch_of "$key")" = "$FACTORY" ] || { echo "$key is not a run of the switched-on factory"; return 1; }
  repo=$(origin_repo "$(dir_of "$key")")
  [ -n "$repo" ] && [ "$(lower "${target%%[@#]*}")" = "$(lower "$repo")" ] || { echo "$target is not in the repo of $key"; return 1; }
  [ "$action" != merge ] || { covers_merge "$key" "$target" "$head"; return; }
  [ "$action" = push ] || { echo "it covers pushing the run's own branch and merging its PR, not $action"; return 1; }
  [ "${target#*@}" = "$key" ] || { echo "$target is not the run's own branch"; return 1; }
  armed_here "$key" || { rechecking && can_recheck "$key"; } || { echo "$key is not running in this session"; return 1; }
}

covers_merge() {
  local key=$1 target=$2 head=$3 pr repo n view base
  can_recheck "$key" || { [ -n "$(run_field "$key" enqueued)" ] && ! held "$key" >/dev/null; } || { echo "$key is not ready to merge"; return 1; }
  pr=$(pr_of "$key")
  [[ $pr =~ github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]] || { echo "$key has no PR"; return 1; }
  repo=${BASH_REMATCH[1]} n=${BASH_REMATCH[2]}
  [ "$(lower "$target")" = "$(lower "$repo#$n")" ] || { echo "$target is not the run's own PR"; return 1; }
  view=$(gh pr view "$pr" --json headRefOid,headRefName,baseRefName,isCrossRepository --jq '"\(.headRefOid) \(.headRefName) \(.isCrossRepository) \(.baseRefName)"' 2>/dev/null)
  base=$(gh api "repos/$repo" --jq .default_branch 2>/dev/null)
  [ -n "$base" ] && [ "$view" = "$head $key false $base" ] || { echo "$target is not at ${head:0:7}, from branch $key of the same repo into its default branch"; return 1; }
  local_checks "$repo" "$head" "$base" || return
  reviewed_by_factory "$key" "$repo" "$n" "$head" "$base"
}

reviewed_by_factory() {
  local key=$1 repo=$2 n=$3 head=$4 merge_base out level at
  merge_base=$(gh api "repos/$repo/compare/$5...$head" --jq .merge_base_commit.sha 2>/dev/null)
  [ -n "$merge_base" ] || { echo "cannot compare $repo#$n with $5"; return 1; }
  out=$(bash "$PLUGIN_ROOT/skills/review/reviewed.sh" check "$repo" "$n" "$head" "$merge_base" "$(bash "$PLUGIN_ROOT/skills/review/reviewed.sh" patch "$repo" "$n")") \
    || { echo "no review: $out"; return 3; }
  read -r level at _ <<<"$out"
  case "$level" in standard|deep) ;; *) echo "a $level review is not enough"; return 3 ;; esac
  jq -e --arg at "$at" '.ended != null and ($at | fromdateiso8601) > (.ended | floor)' "$H/runs/$key.json" >/dev/null \
    || { echo "its review is from before the run ended, so it is the run's own"; return 3; }
  [[ $out == *" high:0" ]] || { echo "the review left high findings open (${out##* })"; return 3; }
}

being_reviewed() {
  local asked
  asked=$(run_field "$1" review_asked)
  [ $(($(date +%s) - ${asked:-0})) -lt "${SDLC_FACTORY_REVIEW_WAIT:-1800}" ] && [[ $2 =~ github\.com/([^/]+)/([^/]+)/pull/([0-9]+) ]] \
    && [ "$(mtime "${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/reviewed/${BASH_REMATCH[1]}_${BASH_REMATCH[2]}_${BASH_REMATCH[3]}")" -lt "$asked" ]
}

only_the_exception() { grep -qE "^  prohibited, also for factory run $1: " <<<"$2" && ! grep -qE '^  (prohibited$|unmet)' <<<"$2"; }

lacks_review() {
  local key=$1 repo n head base asks
  [[ $2 =~ github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]] || return 1
  repo=${BASH_REMATCH[1]} n=${BASH_REMATCH[2]}
  read -r head base < <(gh pr view "$2" --json baseRefName,headRefOid --jq '"\(.headRefOid) \(.baseRefName)"' 2>/dev/null)
  asks=$(bash "$PLUGIN_ROOT/skills/sdlc/asks.sh" check merge "$repo#$n" --sha "$head" --factory "$key")
  only_the_exception "$key" "$asks" || return 1
  reviewed_by_factory "$key" "$repo" "$n" "$head" "$base" >/dev/null
  [ $? = 3 ]
}

ask_recheck() {
  if being_reviewed "$1" "$2"; then echo "waiting $1 $2: its review comes first, then $3"; return 1; fi
  if lacks_review "$1" "$2" && push_base_before_review "$1" "$2"; then
    echo "recheck $1 $2: $3"
    ask_review "$1" "$2" "beside its checks, on the same commit"
  else echo "recheck $1 $2: $3"; fi
}

ask_review() {
  local key=$1 pr=$2 why=$3 asked tries
  read -r asked tries < <(jq -r '"\(.review_asked // 0) \(.reviews // 0)"' "$H/runs/$key.json")
  if [ $(($(date +%s) - asked)) -lt "${SDLC_FACTORY_REVIEW_WAIT:-1800}" ]; then echo "waiting $key $pr: a review was asked for: $why"
  elif [ "$tries" -ge 3 ]; then
    echo "waiting $key $pr: 3 reviews and still $why"
    merge_run "$key" 'del(.reviews, .review_asked)'
    stop_at "$key" "3 reviews of the PR and it still cannot merge: $why"
  else
    merge_run "$key" '.reviews = $n | .review_asked = (now | floor)' --argjson n $((tries + 1))
    echo "review $key $pr: $why"
  fi
}
