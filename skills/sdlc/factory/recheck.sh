# shellcheck shell=bash
# Local checks before a merge, sourced by run.sh. Where GitHub ran no checks on a PR, the factory runs the repo's own on
# the PR's branch with the latest base merged in, one PR at a time, since each merge makes the other results old.
# refs/sdlc-recheck/<branch> is the base merge a recheck made, so one that died before its push can go on from it.
LOCKFILES='(^|/)(package-lock\.json|pnpm-lock\.yaml|yarn\.lock|bun\.lockb?|uv\.lock|poetry\.lock|Gemfile\.lock|go\.mod|Cargo\.lock)$'

. "$PLUGIN_ROOT/skills/deliver/full-run.sh"
CHECKS="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/checks"

local_checks() {
  local repo=$1 head=$2 base=$3 latest why
  latest=$(gh api "repos/$repo/commits/$base" --jq .sha 2>/dev/null) && [ -n "$latest" ] || { echo "cannot read $base of $repo"; return 1; }
  why=$(bash "$PLUGIN_ROOT/skills/deliver/local-checks.sh" status "$head" "$latest") || { echo "local checks: $why"; return 2; }
}

awaits_github() { [ -f "$CHECKS/$1.ci" ] && [ $(($(date +%s) - $(mtime "$CHECKS/$1.ci"))) -lt "${SDLC_FACTORY_CI_WAIT:-600}" ]; }

rechecking() { alive "$(cat "$H/recheck.pid" 2>/dev/null)"; }

take_turn() {
  local taken=0
  lock
  rechecking || { echo $$ > "$H/recheck.pid"; taken=1; }
  unlock
  [ $taken = 1 ]
}

worktree_of() {
  local wt
  wt=$(jq -r '.pass.wt // empty' "$H/runs/$1.json")
  [ -n "$wt" ] || wt="$(dir_of "$1")/.claude/worktrees/$1"
  [ -d "$wt" ] && echo "$wt"
}

github_checks() {
  local count
  count=$(gh pr checks "$1" --json bucket --jq 'map(select(.bucket != "skipping")) | length' 2>&1)
  case "$count" in
    *"no checks reported"*|""|0) awaits_github "$2" && echo some || echo none ;;
    [1-9]|[1-9][0-9]*) echo some ;;
    *) return 1 ;;
  esac
}

fetch_origin() {
  local _
  for _ in 1 2 3; do
    git -C "$1" fetch -q origin 2>/dev/null && return
    sleep "${SDLC_FACTORY_SETTLE:-3}"
  done
  return 1
}

merge_base_in() {
  local out conflicts
  out=$(git -C "$1" merge -q --ff --no-edit "origin/$2" 2>&1) && return
  conflicts=$(git -C "$1" diff --name-only --diff-filter=U)
  git -C "$1" merge --abort 2>/dev/null
  if [ -n "$conflicts" ]; then echo "$3 conflicts with $2 in $(paste -sd' ' - <<<"$conflicts")"
  else echo "$2 does not merge into $3: $(tail -5 <<<"$out" | paste -sd' ' -)"; fi
  return 1
}

can_recheck() {
  case "$(stage_of "$1")" in
    ready) ;;
    needs-you|failed) asked_to_release "$1" ;;
    *) return 1 ;;
  esac && ! held "$1" >/dev/null
}

at_pr_head() {
  local head
  [ "$(git -C "$1" rev-parse --abbrev-ref HEAD)" = "$2" ] || return 1
  head=$(git -C "$1" rev-parse HEAD)
  [ "$head" = "$3" ] || { [ "$head" = "$(git -C "$1" rev-parse -q --verify "refs/sdlc-recheck/$2")" ] && git -C "$1" merge-base --is-ancestor "$3" HEAD; }
}

refresh_deps() {
  local folder
  git -C "$1" diff --name-only "$2" HEAD | { grep -E "$LOCKFILES" || true; } | sed -E 's#^[^/]+$#./&#; s#/[^/]+$##' | sort -u | while read -r folder; do
    bash "$PLUGIN_ROOT/skills/implement/setup-deps.sh" "$(main_checkout "$1")/$folder" "$1/$folder" </dev/null || exit 1
  done
}

# Prints what happened. Exit 1: the user has to look; 3: nothing wrong with the PR, try again later.
check_branch() {
  local key=$1 pr=$2 wt repo branch base head out
  read -r branch base head < <(gh pr view "$pr" --json headRefName,baseRefName,headRefOid --jq '"\(.headRefName) \(.baseRefName) \(.headRefOid)"')
  [ -n "$head" ] || { echo "the PR could not be read"; return 3; }
  wt=$(worktree_of "$key") || { echo "its worktree is gone, so its checks cannot run"; return 1; }
  take_full_run "$wt" || return 3
  fetch_origin "$wt" || { echo "git cannot fetch origin in $wt"; return 1; }
  at_pr_head "$wt" "$branch" "$head" || { echo "$wt is not at the PR's latest commit on $branch"; return 1; }
  repo=$(sed -E 's#.*github\.com/([^/]+/[^/]+)/pull/.*#\1#' <<<"$pr")
  git -C "$wt" merge-base --is-ancestor "origin/$base" "$head" || out=$(bash "$PLUGIN_ROOT/skills/sdlc/asks.sh" check push "$repo@$branch" --factory "$key") \
    || { echo "$base has moved, and your asks do not let the factory push $branch: $out"; return 1; }
  if ! git -C "$wt" merge-base --is-ancestor "origin/$base" HEAD; then
    merge_base_in "$wt" "$base" "$branch" || return 1
    git -C "$wt" update-ref "refs/sdlc-recheck/$branch" HEAD
  fi
  out=$(refresh_deps "$wt" "$head" 2>&1) || { echo "dependencies do not install with the latest $base: $(tail -3 <<<"$out" | paste -sd' ' -)"; return 1; }
  out=$(bash "$PLUGIN_ROOT/skills/deliver/local-checks.sh" run "$wt" "$base" 2>&1) || { echo "local checks fail with the latest $base: $(paste -sd' ' - <<<"$out")"; return 1; }
  echo "$out"
  can_recheck "$key" || { echo "$key changed meanwhile: nothing pushed"; return 3; }
  [ "$(git -C "$wt" rev-parse HEAD)" = "$head" ] && return
  out=$(github_checks "$pr" "$head") || { echo "the checks of $pr could not be read: nothing pushed"; return 3; }
  [ "$out" = none ] || touch "$CHECKS/$(git -C "$wt" rev-parse HEAD).ci"
  git -C "$wt" push -q origin "HEAD:$branch" 2>/dev/null || { echo "$branch could not be pushed with the latest $base"; return 1; }
  wait_for_github "$pr" "$(git -C "$wt" rev-parse HEAD)"
}

wait_for_github() {
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    gh pr view "$1" --json headRefOid,mergeable --jq '"\(.headRefOid) \(.mergeable)"' 2>/dev/null | grep -qE "^$2 (MERGEABLE|CONFLICTING)$" && return
    sleep "${SDLC_FACTORY_SETTLE:-3}"
  done
  return 0
}

recheck() {
  local key=${1:-} pr out code
  in_queue "$key" && can_recheck "$key" && pr=$(pr_of "$key") && [ -n "$pr" ] || { echo "$key has no PR to recheck"; return 1; }
  take_turn || { echo "another recheck is running"; return 1; }
  out=$(check_branch "$key" "$pr"); code=$?
  rm -f "$H/recheck.pid"
  echo "$key: $out"
  case $code in
    0) echo "$key rechecked: merge can go on"; return ;;
    3) return 1 ;;
  esac
  ! can_recheck "$key" || stop_at "$key" "$out"
  return 1
}

stop_at() {
  merge_run "$1" '.stage = "needs-you" | .blockers = [{blocker: $b, fix: "/sdlc tell \($key) \"<your answer>\""}]' --arg b "$2" --arg key "$1"
  echo needs-you > "$H/stage/$1"
  settle_run "$1"
}
