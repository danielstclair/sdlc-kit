# shellcheck shell=bash
# Local checks before a merge, sourced by run.sh. Where GitHub ran no checks on a PR, the factory runs the repo's own on
# the PR's branch with the latest base merged in, one PR at a time, since each merge makes the other results old.
# When only tests failed, deliver/retest.sh sorts them: the branch's own go back to the cook, twice at most; those that fail
# on the base too become tickets and stop the run; when all pass alone, one more full run decides.
# refs/sdlc-recheck/<branch> is the base merge a recheck made, so one that died before its push can go on from it.
# refs/sdlc-deps/<branch> is the commit whose dependencies the checkout holds, for as long as they may not be the branch's own.
# Commands started under the lock get fd 9 closed (deliver/full-run.sh), so nothing they leave running keeps the turn. On a
# function that takes a subshell: bash 3.2 would only move the lock to another fd, which its commands inherit.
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
    git -C "$1" fetch -q origin 2>/dev/null 9>&- && return
    sleep "${SDLC_FACTORY_SETTLE:-3}"
  done
  return 1
}

merge_base_in() {
  local out conflicts
  out=$(git -C "$1" merge -q --ff --no-edit "origin/$2" 2>&1 9>&-) && return
  conflicts=$(git -C "$1" diff --name-only --diff-filter=U)
  git -C "$1" merge --abort 2>/dev/null 9>&-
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

deps_unsettled() { git -C "$1" rev-parse -q --verify "refs/sdlc-deps/$2" >/dev/null; }

settle_deps() {
  local from=$3
  ! deps_unsettled "$1" "$2" || from="refs/sdlc-deps/$2"
  refresh_deps "$1" "$from" || return
  ! deps_unsettled "$1" "$2" || git -C "$1" update-ref -d "refs/sdlc-deps/$2"
}

back_on_branch() {
  git -C "$1" symbolic-ref -q HEAD >/dev/null || ! git -C "$1" merge-base --is-ancestor HEAD "origin/$3" || git -C "$1" checkout -q "$2" 2>/dev/null 9>&-
}

only_tests_failed() { jq -e '[.results[] | select(.exit != 0).name] == ["test"]' "$1.json" >/dev/null; }

in_words() { sed -n "s/^$1"$'\t''//p' <<<"$2" | paste -sd';' - | sed 's/;/; /g'; }

broken_on_base() {
  local dir=$1 key=$2 repo=$3 n=$4 base=$5 record=$6 test title url known tickets=() to
  to=(--board "$dir")
  [ "$(bash "$PLUGIN_ROOT/skills/sdlc/tracker.sh" "$dir" "$key")" = github ] || to=(--print)
  known=$([ "${to[0]}" = --print ] || gh issue list --repo "$repo" --label review-follow-up --state open --limit 1000 --json title,url 2>/dev/null)
  while IFS= read -r test; do
    title="Fix a test that fails on $base too: ${test:0:180}"
    url=$(jq -r --arg t "$title" 'first(.[] | select(.title == $t).url) // empty' <<<"${known:-[]}")
    if [ -n "$url" ]; then echo "known: $url"; continue; fi
    tickets+=("$(jq -cn --arg t "$title" --arg test "$test" --arg b "$base" --arg sha "$(git -C "$dir" rev-parse --short "origin/$base")" '{call: "ticket", serious: true, title: $t,
      item: "\($test) · fails on \($b) without this change", why: "Run on its own at \($sha) of \($b) it fails there too, so no PR gets a clean full test run.",
      fix: "Find out why it fails and fix the test or the code it covers.", check: "Given \($b), when \($test) runs on its own and in the full run, then it passes"}')")
  done
  [ ${#tickets[@]} -gt 0 ] || return 0
  printf '%s\n' "${tickets[@]}" | jq -sc . | sed 's/^/FOLLOW-UPS: /' | bash "$PLUGIN_ROOT/skills/deliver/follow-ups.sh" file "$repo" "$n" "${to[@]}" > "$record.tickets" 2>&1 \
    || { echo "no ticket could be filed: $(paste -sd' ' - < "$record.tickets")"; return; }
  if [ "${to[0]}" = --print ]; then echo "tickets to create: $record.tickets"; else grep '^filed ' "$record.tickets"; fi
}

# Exit codes as check_branch.
full_run() {
  local wt=$1 base=$2 key=$3 repo=$4 n=$5 out code why record sorted mine both
  record="$CHECKS/$(git -C "$wt" rev-parse HEAD)"
  out=$(bash "$PLUGIN_ROOT/skills/deliver/local-checks.sh" run "$wt" "$base" 2>&1); code=$?
  [ $code != 0 ] || { echo "$out"; return; }
  why="local checks fail with the latest $base: $(paste -sd' ' - <<<"$out")"
  [ $code = 1 ] && only_tests_failed "$record" || { echo "$why"; return 1; }
  cp "$record.log" "$record.first.log"
  sorted=$(bash "$PLUGIN_ROOT/skills/deliver/retest.sh" sort "$wt" "$base" "$record.first.log" 2>&1) \
    || { echo "$why. The failed tests were not rerun on their own: $(tail -1 <<<"$sorted")"; return 1; }
  mine=$(in_words branch "$sorted") both=$(in_words both "$sorted")
  [ -z "$both" ] || both="these fail on $base too, so they are not this PR's: $both ($(sed -n $'s/^both\t//p' <<<"$sorted" | (exec 9>&-; broken_on_base "$wt" "$key" "$repo" "$n" "$base" "$record") | paste -sd' ' -))"
  [ -z "$mine" ] || { echo "with the latest $base these tests fail on the branch, alone too, but not on $base: $mine${both:+. Leave alone: $both}. Log: $record.first.log"; return 4; }
  [ -z "$both" ] || { echo "no clean full run is possible yet: $both"; return 1; }
  out=$(bash "$PLUGIN_ROOT/skills/deliver/local-checks.sh" run "$wt" "$base" 2>&1) \
    || { echo "two full runs failed with the latest $base. The first one's failed tests pass alone: $(in_words alone "$sorted"). The second: $(paste -sd' ' - <<<"$out")"; return 1; }
  echo "passed on a second full run, after these passed alone: $(in_words alone "$sorted")"
  echo "$out"
}

# Sets wt, repo, branch, base and head for its caller.
bring_base_in() {
  local key=$1 pr=$2 out
  read -r branch base head < <(gh pr view "$pr" --json headRefName,baseRefName,headRefOid --jq '"\(.headRefName) \(.baseRefName) \(.headRefOid)"' 9>&-)
  [ -n "$head" ] || { echo "the PR could not be read"; return 3; }
  wt=$(worktree_of "$key") || { echo "its worktree is gone, so its checks cannot run"; return 1; }
  fetch_origin "$wt" || { echo "git cannot fetch origin in $wt"; return 1; }
  back_on_branch "$wt" "$branch" "$base"
  at_pr_head "$wt" "$branch" "$head" || { echo "$wt is not at the PR's latest commit on $branch"; return 1; }
  repo=$(sed -E 's#.*github\.com/([^/]+/[^/]+)/pull/.*#\1#' <<<"$pr")
  git -C "$wt" merge-base --is-ancestor "origin/$base" "$head" || out=$(bash "$PLUGIN_ROOT/skills/sdlc/asks.sh" check push "$repo@$branch" --factory "$key" 9>&-) \
    || { echo "$base has moved, and your asks do not let the factory push $branch: $out"; return 1; }
  if ! git -C "$wt" merge-base --is-ancestor "origin/$base" HEAD; then
    merge_base_in "$wt" "$base" "$branch" || return 1
    git -C "$wt" update-ref "refs/sdlc-recheck/$branch" HEAD
  fi
}

push_base() {
  local key=$1 pr=$2 out
  can_recheck "$key" || { echo "$key changed meanwhile: nothing pushed"; return 3; }
  [ "$(git -C "$wt" rev-parse HEAD)" = "$head" ] && return
  out=$(github_checks "$pr" "$head") || { echo "the checks of $pr could not be read: nothing pushed"; return 3; }
  [ "$out" = none ] || touch "$CHECKS/$(git -C "$wt" rev-parse HEAD).ci"
  git -C "$wt" push -q origin "HEAD:$branch" 2>/dev/null || { echo "$branch could not be pushed with the latest $base"; return 1; }
  wait_for_github "$pr" "$(git -C "$wt" rev-parse HEAD)"
}

# Prints what happened. Exit 1: the user has to look; 3: nothing wrong with the PR, try again later; 4: the cook has to fix it.
check_branch() {
  local key=$1 pr=$2 wt repo branch base head out
  if wt=$(worktree_of "$key"); then take_full_run "$wt" || return 3; fi
  bring_base_in "$key" "$pr" || return
  out=$(exec 9>&-; settle_deps "$wt" "$branch" "$head" 2>&1) || { echo "dependencies do not install with the latest $base: $(tail -3 <<<"$out" | paste -sd' ' -)"; return 1; }
  full_run "$wt" "$base" "$key" "$repo" "${pr##*/}" || return
  (exec 9>&-; push_base "$key" "$pr")
}

# Puts the latest base on the PR before its checks run, so that a review can cover the commit they run on.
share_commit() {
  local wt repo branch base head code
  mkdir -p "$CHECKS"
  take_turn || return 1
  bring_base_in "$1" "$2" >/dev/null \
    && { deps_unsettled "$wt" "$branch" || git -C "$wt" update-ref "refs/sdlc-deps/$branch" "$head"; } \
    && push_base "$1" "$2" >/dev/null
  code=$?
  rm -f "$H/recheck.pid"
  return $code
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
  can_recheck "$key" || return 1
  [ $code = 4 ] && back_to_cook "$key" "$out" || stop_at "$key" "$out"
  return 1
}

back_to_cook() {
  local times
  times=$(run_field "$1" sent_back)
  [ "${times:-0}" -lt 2 ] || return 1
  resume_run "$1" "$2" || return 1
  merge_run "$1" '.sent_back = $n' --argjson n $((${times:-0} + 1))
}

stop_at() {
  merge_run "$1" '.stage = "needs-you" | .blockers = [{blocker: $b, fix: "/sdlc tell \($key) \"<your answer>\""}]' --arg b "$2" --arg key "$1"
  echo needs-you > "$H/stage/$1"
  settle_run "$1"
}
