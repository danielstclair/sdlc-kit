#!/usr/bin/env bash
# The state and limits of release --until-clean, one PR at a time, in $SDLC_KIT_HOME/land/<owner>_<repo>_<N>.json. It never pushes.
#   land.sh start <repo dir> <N> "<the user's words>" → finds or makes the checkout of the PR's branch and records the merge
#       ask; an unfinished PR goes on where it was, a stopped one starts over. Prints {dir, branch, base, new, dirty, round, open, next}:
#       new = not set up yet, dirty = has uncommitted files, next = the step to go on with: review, fix, push, conflict or merge
#   land.sh round <N> < {"earlier": [{"id", "verdict": "resolved|open", "evidence"}], "findings": [{"file", "line", "severity", "issue", "fix"}]}
#       → records a review round of the checkout's HEAD: "clean", "fix" and the open findings (exit 1), or "stop: <why>" (exit 3)
#   land.sh sync <N>   → merges the PR's latest base into the checkout: "synced <head>", to push next, or "conflict: <files>" (exit 1)
#   land.sh gate <N>   → "ready <head>" once the clean review covers the pushed head, the repo's own checks pass on it with the
#       latest base and GitHub's are not red, and meets the ask there; else "push|sync|review|checks|ci: <why>" (exit 1)
#   land.sh finish <N> → after the merge: closes the ask and removes the checkout that start made
#   land.sh report     → where each PR of this repo stands, merged ones for a day, and how to drop the ask of one that stopped
# round, sync, gate and finish take the repo from the current folder, or from --dir <repo dir>. The first three print
# "merged: …" (exit 1) when the PR is merged already, "push: …" when it does not have the checkout's commits, and "retry: …"
# when GitHub did not answer.
set -uo pipefail
PLUGIN_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$PLUGIN_ROOT/skills/sdlc/lib.sh"
ASKS="$PLUGIN_ROOT/skills/sdlc/asks.sh"
REVIEWED="$PLUGIN_ROOT/skills/review/reviewed.sh"
CHECKS="$PLUGIN_ROOT/skills/deliver/local-checks.sh"
CONDITION="a review round finds nothing medium or higher"
MAX_ROUNDS=5
MAX_FIXES=2
STORE="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/land"

usage() { sed -n '3,16s/^# *//p' "$0" >&2; exit 2; }
fail() { echo "$1"; exit 1; }
field() { jq -r --arg f "$1" '.[$f] // empty' "$state"; }
save() { mkdir -p "$STORE"; cat > "$state.tmp" && mv "$state.tmp" "$state"; }
update() { local next; next=$(jq "$@" "$state") && save <<<"$next"; }
take_back() { bash "$ASKS" unmeet "$(field ask)" "$CONDITION" "$repo#$n" --dir "$(field main)" >/dev/null 2>&1 || true; }
stop() { take_back; update --arg why "$1" '.stop = $why'; echo "stop: $1"; exit 3; }
refuse() { echo "stop: $1"; exit 3; }
head_of() { git -C "$dir" rev-parse HEAD; }
clean_tree() { [ -z "$(uncommitted "$dir")" ]; }
blocking() { uncommitted "$dir" | cut -c4- | awk 'NR <= 10 { list = list (NR > 1 ? ", " : "") $0 } END { print list (NR > 10 ? " and " NR - 10 " more" : "") }'; }
pr_view() { gh pr view "$n" --repo "$repo" --json state,headRefName,baseRefName,headRefOid,isCrossRepository; }

send_back() {
  update '.sent_back += 1'
  [ "$(field sent_back)" -le "$MAX_ROUNDS" ] || stop "it was sent back more than $MAX_ROUNDS times before the merge, last for: $1"
  fail "$1"
}

checkout_of() {
  local path
  [ "$(git -C "$1" symbolic-ref -q --short HEAD)" != "$2" ] || { echo "$1"; return; }
  path=$(git -C "$1" worktree list --porcelain | awk -v ref="branch refs/heads/$2" '/^worktree /{path = substr($0, 10)} $0 == ref {print path}')
  [ ! -e "$path/.git" ] || echo "$path"
}

ask_open() { bash "$ASKS" list --json --dir "$(field main)" | jq -e --arg id "$(field ask)" 'any(.[]; .id == $id)' >/dev/null; }

look_again() {
  local view state_now
  view=$(pr_view) && [ -n "$view" ] || send_back "retry: cannot read $repo#$n"
  state_now=$(jq -r .state <<<"$view")
  [ "$state_now" != MERGED ] || fail "merged: run land.sh finish $n"
  [ "$state_now" = OPEN ] || stop "the PR was closed"
  ask_open || stop "the ask to merge it was withdrawn"
  (. "$PLUGIN_ROOT/skills/sdlc/factory/recheck.sh"; ! deps_unsettled "$dir" "$(field branch)" || back_on_branch "$dir" "$(field branch)" "$(field base)")
  [ "$(git -C "$dir" rev-parse --abbrev-ref HEAD)" = "$(field branch)" ] || refuse "$dir is no longer on $(field branch)"
  bash "$ASKS" check push "$repo@$(field branch)" --dir "$dir" >/dev/null || stop "the user's asks do not allow a push to $(field branch)"
  git -C "$dir" fetch -q origin || send_back "retry: cannot fetch origin"
  update --arg b "$(jq -r .baseRefName <<<"$view")" '.base = $b'
  pr_head=$(jq -r .headRefOid <<<"$view")
  git -C "$dir" cat-file -e "$pr_head" || send_back "retry: cannot fetch ${pr_head:0:7}"
  if [ "$(head_of)" != "$pr_head" ] && git -C "$dir" merge-base --is-ancestor HEAD "$pr_head"; then
    git -C "$dir" merge -q --ff-only "$pr_head" >&2 || refuse "uncommitted files in $dir are in the way of the PR's new commits: $(blocking)"
  fi
  git -C "$dir" merge-base --is-ancestor "$pr_head" HEAD || stop "$dir and the PR each have commits the other lacks"
}

merging() { git -C "$dir" rev-parse -q --verify MERGE_HEAD >/dev/null; }

pushed() { [ "$pr_head" = "$(head_of)" ] || send_back "push: $(head_of | cut -c1-7) is not on the PR yet"; }

protected() {
  local default rules
  case "$1" in main|master|dev) return 0 ;; esac
  default=$(gh api "repos/$repo" --jq .default_branch) && rules=$(gh api "repos/$repo/branches/$1" --jq .protected) || fail "retry: cannot read the branches of $repo"
  [ "$1" = "$default" ] || [ "$rules" != false ]
}

registered() { git -C "$main" worktree list --porcelain | awk -v p="worktree $dir" '$0 == p { on = 1 } $0 == "" { on = 0 } on'; }

undo_half_start() {
  [ -f "$state" ] && [ -n "$(field starting)" ] || return 0
  local dir
  dir=$(field dir)
  if grep -qx "locked initializing" <<<"$(registered)"; then git -C "$main" worktree remove --force --force "$dir" >&2; fi
}

make_checkout() {
  local main=$1 branch=$2 exclude
  dir="$main/.claude/worktrees/${branch//\//-}"
  exclude=$(git -C "$main" rev-parse --path-format=absolute --git-path info/exclude)
  git -C "$main" check-ignore -q .claude/worktrees/x || { mkdir -p "$(dirname "$exclude")"; echo ".claude/worktrees" >> "$exclude"; }
  git -C "$main" show-ref -q --verify "refs/heads/$branch" || git -C "$main" branch -q "$branch" "$3" || refuse "cannot create $branch"
  jq -n --argjson was "${before:-null}" --arg n "$n" --arg dir "$dir" --arg main "$main" --arg branch "$branch" \
    '{round: 0, findings: [], low: []} + $was + {pr: $n, dir: $dir, main: $main, branch: $branch, made: true, new: true, starting: true}' | save
  rmdir "$dir" 2>/dev/null
  [ -d "$dir" ] || ! grep -qxF "branch refs/heads/$branch" <<<"$(registered)" || git -C "$main" worktree remove --force --force "$dir" >&2
  [ ! -d "$dir" ] || { restore; refuse "cannot check out $branch: $dir exists"; }
  [ -z "$(registered)" ] || { restore; refuse "cannot check out $branch: git keeps $dir for another checkout"; }
  LC_ALL=C git -C "$main" worktree add -q "$dir" "$branch" >&2 || { git -C "$main" worktree remove --force --force "$dir" >&2; restore; refuse "cannot check out $branch"; }
}

restore() { if [ -n "$before" ]; then save <<<"$before"; else rm -f "$state"; fi; }

describe() {
  jq -c --arg head "$(head_of)" --arg pr "$pr_head" --argjson dirty "$(clean_tree && echo false || echo true)" --argjson merging "$(merging && echo true || echo false)" '[.findings[] | select(.open)] as $open
    | {dir, branch, base, new, dirty: $dirty, round, open: $open, next: (if $merging then "conflict" elif $open != [] and .head == $head then "fix" elif $pr != $head then "push" elif .clean == null then "review" else "merge" end)}' "$state"
}

refuse_start() {
  [ "$made" != true ] || [ -n "$known" ] || { restore; git -C "$main" worktree remove "$dir" >&2; }
  refuse "$1"
}

start() {
  local words=$1 view branch base fork main made=false new=false known='' before='' key ask deps
  [ ! -f "$state" ] || before=$(cat "$state")
  if [ -f "$state" ] && [ -z "$(field stop)$(field merged)$(field starting)" ] && [ -d "$(field dir)" ]; then
    dir=$(field dir)
    look_again
    describe
    return
  fi
  view=$(pr_view) && [ -n "$view" ] || fail "retry: cannot read $repo#$n"
  [ ! -f "$state" ] || [ -n "$(field merged)" ] || [ "$(jq -r .state <<<"$view")" != MERGED ] || fail "merged: run land.sh finish $n"
  read -r branch base pr_head fork < <(jq -r '"\(.headRefName) \(.baseRefName) \(.headRefOid) \(.isCrossRepository)"' <<<"$view")
  [ "$(jq -r .state <<<"$view")" = OPEN ] || refuse "$repo#$n is not open"
  [ "$fork" = false ] || refuse "$repo#$n comes from a fork"
  ! protected "$branch" || refuse "$branch is a protected or shared branch"
  git -C "$dir" fetch -q origin || fail "retry: cannot fetch origin"
  bash "$ASKS" check push "$repo@$branch" --dir "$dir" >/dev/null || refuse "the user's asks do not allow a push to $branch"
  main=$(main_checkout "$dir")
  undo_half_start
  dir=$(checkout_of "$main" "$branch")
  known=$dir
  if [ -z "$dir" ]; then make_checkout "$main" "$branch" "$pr_head"; made=true new=true
  elif [ -f "$state" ] && [ "$(field dir)" = "$dir" ]; then made=$(jq '.made == true' "$state") new=$(jq '.new == true' "$state") deps=$(field deps); fi
  deps=${deps:-$(head_of)}
  key=$(branch_key "$dir")
  [ -z "$key" ] || [ -z "$(repo_marker "$dir" "factory-$key.run")" ] || refuse_start "a live factory run owns $branch"
  clean_tree || { [ "$made" = true ] && merging; } || refuse_start "uncommitted files in $dir: $(blocking)"
  [ "$(head_of)" = "$pr_head" ] || git -C "$dir" merge -q --ff-only "$pr_head" >&2
  git -C "$dir" merge-base --is-ancestor "$pr_head" HEAD && { [ "$(head_of)" = "$pr_head" ] || { [ -n "$known" ] && [ "$made" = true ] && [ -z "$(field starting)" ]; }; } || refuse_start "$dir has commits that are not on the PR"
  ask=$(bash "$ASKS" list --all --json --dir "$dir" | jq -r --arg t "$repo#$n" --arg c "$CONDITION" \
    '[.[] | select((.status | IN("open", "settled")) and .targets == [$t] and any(.conditions[]; .text == $c)).id] | last // empty')
  [ -n "$ask" ] || ask=$(jq -cn --arg w "$words" --arg t "$repo#$n" --arg c "$CONDITION" \
    '{words: $w, kind: "approval", actions: ["merge"], targets: [$t], conditions: [$c]}' | bash "$ASKS" add --dir "$dir") || refuse_start "cannot record the ask"
  jq -n --arg n "$n" --arg ask "$ask" --arg dir "$dir" --arg main "$main" --arg branch "$branch" --arg base "$base" --arg deps "$deps" --argjson made "$made" --argjson new "$new" \
    '{pr: $n, ask: $ask, dir: $dir, main: $main, branch: $branch, base: $base, made: $made, new: $new, deps: $deps, round: 0, sent_back: 0, findings: [], low: []}' | save
  take_back
  describe
}

VALID='(.earlier | type == "array") and (.findings | type == "array")
  and all(.earlier[]; (.verdict | IN("resolved", "open")) and ((.evidence // "") | length > 0))
  and all(.findings[]; (.severity | IN("high", "medium", "low")) and ((.issue // "") | length > 0))'

JUDGE='.round += 1 | .head = $head | .new = false
  | .findings |= map(if .open then .fixes += 1 | .open = (.id as $id | any($in.earlier[]; .id == $id and .verdict == "open")) else . end)'
RECORD='reduce ($in.findings[] | select(.severity != "low")) as $f (.;
      ([.findings[] | select(.file == $f.file and .issue == $f.issue).id] | first) as $known
      | if $known then .findings |= map(if .id == $known then .open = true else . end)
        else .findings += [$f + {id: "F\(.findings | length + 1)", fixes: 0, open: true}] end)
  | .low = (.low + [$in.findings[] | select(.severity == "low")] | unique_by(.file, .issue))
  | .repeats = 0
  | .clean = (if any(.findings[]; .open) then null else $head end)'

round() {
  local in head missing survived open
  in=$(jq -ce "select($VALID)" 2>/dev/null) && [ -n "$in" ] || { echo "round wants {\"earlier\": [...], \"findings\": [...]} on stdin" >&2; exit 2; }
  missing=$(jq -r --argjson in "$in" '[.findings[] | select(.open).id] - [$in.earlier[].id] | join(", ")' "$state")
  [ -z "$missing" ] || { echo "no verdict for $missing: check each one, then record the round" >&2; exit 2; }
  look_again
  pushed
  head=$(head_of)
  bash "$REVIEWED" check "$repo" "$n" "$head" "" "$(bash "$REVIEWED" patch "$repo" "$n")" >/dev/null || { echo "no review is recorded at ${head:0:7}" >&2; exit 2; }
  open=$(jq '[.findings[] | select(.open)] | length' "$state")
  if [ "$open" != 0 ] && [ "$(field head)" = "$head" ]; then
    update --argjson in "$in" --arg head "$head" "(.repeats + 1) as \$again | $RECORD | .repeats = \$again"
    [ "$(field repeats)" -le "$MAX_FIXES" ] || stop "no fix was committed since round $(field round)"
    to_fix
  fi
  update --argjson in "$in" --arg head "$head" "$JUDGE | $RECORD"
  survived=$(jq -r --argjson max $MAX_FIXES '[.findings[] | select(.open and .fixes >= $max).issue] | join("; ")' "$state")
  [ -z "$survived" ] || stop "still there after $MAX_FIXES fixes: $survived"
  [ "$(field round)" -le "$MAX_ROUNDS" ] || stop "more than $MAX_ROUNDS review rounds"
  [ -z "$(field clean)" ] || { echo clean; return; }
  [ "$(field round)" -lt "$MAX_ROUNDS" ] || stop "findings are still open after $MAX_ROUNDS review rounds"
  take_back
  to_fix
}

to_fix() {
  echo fix
  jq -c '[.findings[] | select(.open)]' "$state"
  exit 1
}

sync() {
  local base out conflicts
  conflicts=$(git -C "$dir" diff --name-only --diff-filter=U | paste -sd' ' -)
  ! merging || fail "conflict: ${conflicts:-resolved, not committed yet}"
  look_again
  base=$(field base)
  if ! git -C "$dir" merge-base --is-ancestor "origin/$base" HEAD && ! out=$(git -C "$dir" merge -q --no-edit "origin/$base" 2>&1); then
    conflicts=$(git -C "$dir" diff --name-only --diff-filter=U | paste -sd' ' -)
    send_back "conflict: ${conflicts:-$out}"
  fi
  out=$(. "$PLUGIN_ROOT/skills/sdlc/factory/recheck.sh"; settle_deps "$dir" "$(field branch)" "$(field deps)" 2>&1) \
    || send_back "checks: dependencies do not install with the latest $base: $(tail -3 <<<"$out" | paste -sd' ' -)"
  update --arg h "$(head_of)" '.deps = $h'
  echo "synced $(head_of)"
}

gate() {
  local base head out latest
  look_again
  clean_tree || refuse "uncommitted files in $dir: $(blocking)"
  pushed
  base=$(field base) head=$(head_of)
  git -C "$dir" merge-base --is-ancestor "origin/$base" HEAD || send_back "sync: $base has moved"
  [ -n "$(field clean)" ] || fail "review: no clean round yet"
  out=$(bash "$REVIEWED" check "$repo" "$n" "$head" "$(git -C "$dir" merge-base "origin/$base" HEAD)" "$(bash "$REVIEWED" patch "$repo" "$n")")
  [[ $out == *" $(field clean) high:0" ]] || send_back "review: the clean round does not cover ${head:0:7}"
  [ "$(field deps)" = "$head" ] && ! git -C "$dir" rev-parse -q --verify "refs/sdlc-deps/$(field branch)" >/dev/null || send_back "sync: the dependencies of ${head:0:7} are not installed yet"
  latest=$(git -C "$dir" rev-parse "origin/$base")
  bash "$CHECKS" status "$head" "$latest" >/dev/null || out=$(bash "$CHECKS" run "$dir" "$base" 2>&1) || { [ $? != 75 ] || send_back "retry: $out"; send_back "checks: $out"; }
  case "$(bash "$PLUGIN_ROOT/skills/check-pr/ci.sh" wait "$repo" "$n" "$head")" in pass|none) ;; *) send_back "ci: GitHub's checks are not green at ${head:0:7}" ;; esac
  bash "$ASKS" meet "$(field ask)" "$CONDITION" "$repo#$n" --dir "$dir" --sha "$head" \
    --evidence "land: round $(field round) was clean and the repo's own checks pass at ${head:0:7}" >&2 || refuse "the ask cannot be met"
  echo "ready $head"
}

finish() {
  local main
  main=$(field main)
  [ "$(pr_view | jq -r .state)" = MERGED ] || fail "$repo#$n is not merged"
  ! ask_open || bash "$ASKS" satisfy "$(field ask)" --dir "$main" --evidence "$repo#$n merged by land" >&2 || fail "the ask $(field ask) could not be closed"
  if [ "$(field made)" = true ] && [ -d "$dir" ]; then
    { [ "$(git -C "$dir" rev-parse --abbrev-ref HEAD)" = "$(field branch)" ] && git -C "$main" worktree remove "$dir"; } || echo "kept $dir"
  fi
  update '.merged = now | .stop = null'
  echo "finished $repo#$n"
}

report() {
  local f
  for f in "$STORE/${repo//\//_}_"*.json; do
    [ -f "$f" ] || continue
    ! jq -e '.merged != null and now - .merged > 86400' "$f" >/dev/null || { rm "$f"; continue; }
    jq -r --arg asks "$ASKS" '"#\(.pr) \(if .merged then "merged" elif .starting then "not started: run land.sh start \(.pr) again" elif .stop then "stopped: \(.stop)" elif .clean then "clean at \(.clean[0:7])" else "in progress" end) · round \(.round) · \(.dir)",
      (.findings[] | "  \(if .open then "open" else "fixed" end) \(.severity) \(.file):\(.line) \(.issue)"),
      (.low[] | "  low \(.file):\(.line) \(.issue)"),
      (if .stop and .ask and (.starting | not) then "  to merge it anyway: bash \($asks) withdraw \(.ask) --dir \(.main) --evidence \"<your words>\"" else empty end)' "$f"
  done
}

cmd=${1:-} where=.
[ $# -gt 0 ] && shift
case "$cmd" in
  start) [ $# = 3 ] || usage; where=$1; shift ;;
  round|sync|gate|finish) [ $# = 1 ] || { [ $# = 3 ] && [ "$2" = --dir ]; } || usage; where=${3:-.} ;;
  report) where=${2:-.} ;;
  *) usage ;;
esac
dir=$(git -C "$where" rev-parse --show-toplevel) || exit 2
repo=$(origin_repo "$dir") n=${1:-} pr_head=
[ "$cmd" != report ] || { report; exit; }
[[ $n =~ ^[0-9]+$ ]] || usage
state="$STORE/${repo//\//_}_$n.json"
[ "$cmd" != start ] || { start "$2"; exit; }
[ -f "$state" ] || refuse "land.sh start $repo#$n first"
[ -z "$(field starting)" ] || [ "$cmd" = finish ] || refuse "land.sh start $repo#$n first"
[ -z "$(field stop)" ] || [ "$cmd" = finish ] || refuse "$(field stop)"
[ -z "$(field merged)" ] || { echo "finished $repo#$n"; exit; }
dir=$(field dir)
"$cmd"
