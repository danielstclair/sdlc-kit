# shellcheck shell=bash
# Local checks before a merge, sourced by run.sh. Where GitHub ran no checks on a PR, the factory runs the repo's own on
# the PR's branch with the latest base merged in, one PR at a time, since each merge makes the other results old.

local_checks() {
  local repo=$1 head=$2 base=$3 latest why
  latest=$(gh api "repos/$repo/commits/$base" --jq .sha 2>/dev/null) && [ -n "$latest" ] || { echo "cannot read $base of $repo"; return 1; }
  why=$(bash "$PLUGIN_ROOT/skills/deliver/local-checks.sh" status "$repo" "$head" "$latest") || { echo "local checks: $why"; return 1; }
}

rechecking() { alive "$(cat "$H/recheck.pid" 2>/dev/null)"; }

worktree_of() {
  local wt
  wt=$(jq -r '.pass.wt // empty' "$H/runs/$1.json")
  [ -n "$wt" ] || wt="$(dir_of "$1")/.claude/worktrees/$1"
  [ -d "$wt" ] && echo "$wt"
}

stop_at() {
  merge_run "$1" '.stage = "needs-you" | .blockers = [{blocker: $b, fix: $f}]' --arg b "$2" --arg f "$3"
  echo needs-you > "$H/stage/$1"
  settle_run "$1"
  return 1
}

settled_on_github() {
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    gh pr view "$1" --json headRefOid,mergeable --jq '"\(.headRefOid) \(.mergeable)"' 2>/dev/null | grep -qE "^$2 (MERGEABLE|CONFLICTING)$" && return
    sleep "${SDLC_FACTORY_SETTLE:-3}"
  done
}

recheck() {
  local key=${1:-} pr wt repo branch base head out tell
  in_queue "$key" && [ "$(stage_of "$key")" = ready ] || { echo "$key has no ready PR"; return 1; }
  rechecking && { echo "another recheck is running"; return 1; }
  echo $$ > "$H/recheck.pid"
  tell="/sdlc tell $key \"<your answer>\""
  pr=$(pr_of "$key")
  read -r branch base head < <(gh pr view "$pr" --json headRefName,baseRefName,headRefOid --jq '"\(.headRefName) \(.baseRefName) \(.headRefOid)"')
  [ -n "$head" ] || { echo "$key: PR unreadable"; return 1; }
  wt=$(worktree_of "$key") || { stop_at "$key" "its worktree is gone, so its checks cannot run" "/sdlc retry $key"; return 1; }
  repo=$(origin_repo "$wt")
  git -C "$wt" fetch -q origin || { echo "$key: cannot fetch origin"; return 1; }
  [ "$(git -C "$wt" rev-parse --abbrev-ref HEAD) $(git -C "$wt" rev-parse HEAD)" = "$branch $head" ] \
    || { stop_at "$key" "$wt is not at the PR's latest commit" "bring it to $branch, then $tell"; return 1; }
  if ! git -C "$wt" merge-base --is-ancestor "origin/$base" HEAD; then
    out=$(bash "$PLUGIN_ROOT/skills/sdlc/asks.sh" check push "$repo@$branch") \
      || { stop_at "$key" "$base has moved, and your asks do not let the factory push $branch: $out" "$tell"; return 1; }
    git -C "$wt" merge -q --no-edit "origin/$base" >/dev/null 2>&1 \
      || { git -C "$wt" merge --abort 2>/dev/null; stop_at "$key" "$branch conflicts with $base" "$tell"; return 1; }
  fi
  out=$(bash "$PLUGIN_ROOT/skills/deliver/local-checks.sh" run "$wt" "$base" 2>&1) \
    || { stop_at "$key" "local checks fail with the latest $base: $(paste -sd' ' - <<<"$out")" "$tell"; return 1; }
  echo "$out"
  if [ "$(git -C "$wt" rev-parse HEAD)" != "$head" ]; then
    head=$(git -C "$wt" rev-parse HEAD)
    git -C "$wt" push -q origin "HEAD:$branch" || { stop_at "$key" "cannot push $branch with the latest $base" "$tell"; return 1; }
  fi
  settled_on_github "$pr" "$head"
  echo "$key rechecked: merge can go on"
}
