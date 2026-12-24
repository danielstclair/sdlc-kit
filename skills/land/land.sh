#!/usr/bin/env bash
# The state and limits of /land, one PR at a time, in $SDLC_KIT_HOME/land/<owner>_<repo>_<N>.json. It never pushes.
#   land.sh start <repo dir> <N> "<the user's words>" → finds or makes the checkout of the PR's branch and records the merge
#       ask; an unfinished PR goes on where it was, a stopped one starts over. Prints {dir, branch, base, new, round, open}
#   land.sh round <N> < {"earlier": [{"id", "verdict": "resolved|open", "evidence"}], "findings": [{"file", "line", "severity", "issue", "fix"}]}
#       → records a review round of the checkout's HEAD: "clean", "fix" and the open findings (exit 1), or "stop: <why>" (exit 3)
#   land.sh sync <N>   → merges the PR's latest base into the checkout: "synced <head>", to push next, or "conflict: <files>" (exit 1)
#   land.sh gate <N>   → "ready <head>" once the clean review covers the pushed head, the repo's own checks pass on it with the
#       latest base and GitHub's are not red, and meets the ask there; else "push|sync|review|checks|ci: <why>" (exit 1)
#   land.sh finish <N> → after the merge: closes the ask and removes the checkout that start made
#   land.sh report     → where each PR of this repo stands, and how to drop the ask of one that stopped
# round, sync, gate and finish take the repo from the current folder, or from --dir <repo dir>.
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

usage() { sed -n '3,13s/^# *//p' "$0" >&2; exit 2; }
fail() { echo "$1"; exit 1; }
field() { jq -r --arg f "$1" '.[$f] // empty' "$state"; }
save() { mkdir -p "$STORE"; cat > "$state.tmp" && mv "$state.tmp" "$state"; }
update() { local next; next=$(jq "$@" "$state") && save <<<"$next"; }
stop() { update --arg why "$1" '.stop = $why'; echo "stop: $1"; exit 3; }
refuse() { echo "stop: $1"; exit 3; }
head_of() { git -C "$dir" rev-parse HEAD; }
clean_tree() { [ -z "$(git -C "$dir" status --porcelain -- ':(top,exclude).sdlc' ':(top,exclude).prove-it' ':(top,exclude)node_modules.relink')" ]; }
pr_view() { gh pr view "$n" --repo "$repo" --json state,headRefName,baseRefName,headRefOid,isCrossRepository; }

send_back() {
  update '.sent_back += 1'
  [ "$(field sent_back)" -le "$MAX_ROUNDS" ] || stop "it was sent back more than $MAX_ROUNDS times before the merge, last for: $1"
  fail "$1"
}

checkout_of() {
  git -C "$1" worktree list --porcelain | awk -v ref="branch refs/heads/$2" '/^worktree /{path = substr($0, 10)} $0 == ref {print path}'
}

protected() {
  local default
  case "$1" in main|master|dev) return 0 ;; esac
  default=$(gh api "repos/$repo" --jq .default_branch) || return 0
  [ "$1" != "$default" ] && [ "$(gh api "repos/$repo/branches/$1" --jq .protected)" = false ] && return 1
  return 0
}

make_checkout() {
  local main=$1 branch=$2 exclude
  dir="$main/.claude/worktrees/${branch//\//-}"
  exclude=$(git -C "$main" rev-parse --path-format=absolute --git-path info/exclude)
  git -C "$main" check-ignore -q .claude/worktrees/x || { mkdir -p "$(dirname "$exclude")"; echo ".claude/worktrees" >> "$exclude"; }
  git -C "$main" show-ref -q --verify "refs/heads/$branch" || git -C "$main" branch -q "$branch" "$3" || refuse "cannot create $branch"
  git -C "$main" worktree add -q "$dir" "$branch" >&2 || refuse "cannot check out $branch"
}

describe() { jq -c '{dir, branch, base, new: .made, round, open: [.findings[] | select(.open)]}' "$state"; }

start() {
  local words=$1 view branch base head fork main made=false key ask
  if [ -f "$state" ] && [ -z "$(field stop)" ] && [ -d "$(field dir)" ]; then describe; return; fi
  view=$(pr_view) || refuse "cannot read $repo#$n"
  read -r branch base head fork < <(jq -r '"\(.headRefName) \(.baseRefName) \(.headRefOid) \(.isCrossRepository)"' <<<"$view")
  [ "$(jq -r .state <<<"$view")" = OPEN ] || refuse "$repo#$n is not open"
  [ "$fork" = false ] || refuse "$repo#$n comes from a fork"
  ! protected "$branch" || refuse "$branch is a protected or shared branch"
  git -C "$dir" fetch -q origin || refuse "cannot fetch origin"
  bash "$ASKS" check push "$repo@$branch" --dir "$dir" >/dev/null || refuse "the user's asks do not allow a push to $branch"
  main=$(main_checkout "$dir")
  dir=$(checkout_of "$main" "$branch")
  [ -n "$dir" ] || { make_checkout "$main" "$branch" "$head"; made=true; }
  key=$(branch_key "$dir")
  [ -z "$key" ] || [ -z "$(repo_marker "$dir" "factory-$key.run")" ] || refuse "a live factory run owns $branch"
  clean_tree || refuse "uncommitted files in $dir"
  git -C "$dir" merge -q --ff-only "$head" >&2 && [ "$(head_of)" = "$head" ] || refuse "$dir has commits that are not on the PR"
  ask=$(bash "$ASKS" list --json --dir "$dir" | jq -r --arg t "$repo#$n" --arg c "$CONDITION" \
    '[.[] | select(.status == "open" and .targets == [$t] and any(.conditions[]; .text == $c)).id] | last // empty')
  [ -n "$ask" ] || ask=$(jq -cn --arg w "$words" --arg t "$repo#$n" --arg c "$CONDITION" \
    '{words: $w, kind: "approval", actions: ["merge"], targets: [$t], conditions: [$c]}' | bash "$ASKS" add --dir "$dir") || refuse "cannot record the ask"
  jq -n --arg n "$n" --arg ask "$ask" --arg dir "$dir" --arg main "$main" --arg branch "$branch" --arg base "$base" --argjson made $made \
    '{pr: $n, ask: $ask, dir: $dir, main: $main, branch: $branch, base: $base, made: $made, round: 0, sent_back: 0, findings: [], low: []}' | save
  describe
}

VALID='(.earlier | type == "array") and (.findings | type == "array")
  and all(.earlier[]; (.verdict | IN("resolved", "open")) and ((.evidence // "") | length > 0))
  and all(.findings[]; (.severity | IN("high", "medium", "low")) and ((.issue // "") | length > 0))'

RECORD='.round += 1 | .head = $head
  | .findings |= map(if .open then .fixes += 1 | .open = (.id as $id | any($in.earlier[]; .id == $id and .verdict == "open")) else . end)
  | reduce ($in.findings[] | select(.severity != "low")) as $f (.;
      ([.findings[] | select(.file == $f.file and .issue == $f.issue).id] | first) as $known
      | if $known then .findings |= map(if .id == $known then .open = true else . end)
        else .findings += [$f + {id: "F\(.findings | length + 1)", fixes: 0, open: true}] end)
  | .low = (.low + [$in.findings[] | select(.severity == "low")] | unique_by(.file, .issue))
  | .clean = (if any(.findings[]; .open) then null else $head end)'

round() {
  local in head missing survived open
  in=$(jq -ce "select($VALID)" 2>/dev/null) && [ -n "$in" ] || { echo "round wants {\"earlier\": [...], \"findings\": [...]} on stdin" >&2; exit 2; }
  missing=$(jq -r --argjson in "$in" '[.findings[] | select(.open).id] - [$in.earlier[].id] | join(", ")' "$state")
  [ -z "$missing" ] || { echo "no verdict for $missing: check each one, then record the round" >&2; exit 2; }
  head=$(head_of)
  bash "$REVIEWED" check "$repo" "$n" "$head" "" "$(bash "$REVIEWED" patch "$repo" "$n")" >/dev/null || { echo "no review is recorded at ${head:0:7}" >&2; exit 2; }
  open=$(jq '[.findings[] | select(.open)] | length' "$state")
  [ "$open" = 0 ] || [ "$(field head)" != "$head" ] || stop "no fix was committed since the last round"
  update --argjson in "$in" --arg head "$head" "$RECORD"
  survived=$(jq -r --argjson max $MAX_FIXES '[.findings[] | select(.open and .fixes >= $max).issue] | join("; ")' "$state")
  [ -z "$survived" ] || stop "still there after $MAX_FIXES fixes: $survived"
  [ "$(field round)" -le "$MAX_ROUNDS" ] || stop "more than $MAX_ROUNDS review rounds"
  [ -z "$(field clean)" ] || { echo clean; return; }
  [ "$(field round)" -lt "$MAX_ROUNDS" ] || stop "findings are still open after $MAX_ROUNDS review rounds"
  echo fix
  jq -c '[.findings[] | select(.open)]' "$state"
  exit 1
}

refresh_base() {
  local base
  base=$(pr_view | jq -r .baseRefName) && [ -n "$base" ] || fail "sync: $repo#$n cannot be read"
  update --arg b "$base" '.base = $b'
  git -C "$dir" fetch -q origin || fail "sync: cannot fetch origin"
}

sync() {
  local base before out conflicts
  conflicts=$(git -C "$dir" diff --name-only --diff-filter=U | paste -sd' ' -)
  [ -z "$conflicts" ] || fail "conflict: $conflicts"
  refresh_base
  base=$(field base) before=$(head_of)
  if ! git -C "$dir" merge-base --is-ancestor "origin/$base" HEAD; then
    if ! out=$(git -C "$dir" merge -q --no-edit "origin/$base" 2>&1); then
      conflicts=$(git -C "$dir" diff --name-only --diff-filter=U | paste -sd' ' -)
      send_back "conflict: ${conflicts:-$out}"
    fi
    out=$(. "$PLUGIN_ROOT/skills/sdlc/factory/recheck.sh"; refresh_deps "$dir" "$before" 2>&1) \
      || send_back "checks: dependencies do not install with the latest $base: $(tail -3 <<<"$out" | paste -sd' ' -)"
  fi
  echo "synced $(head_of)"
}

gate() {
  local base head out latest
  refresh_base
  base=$(field base) head=$(head_of)
  clean_tree || fail "push: uncommitted files in $dir"
  [ "$(pr_view | jq -r .headRefOid)" = "$head" ] || fail "push: ${head:0:7} is not on the PR yet"
  git -C "$dir" merge-base --is-ancestor "origin/$base" HEAD || fail "sync: $base has moved"
  [ -n "$(field clean)" ] || fail "review: no clean round yet"
  out=$(bash "$REVIEWED" check "$repo" "$n" "$head" "$(git -C "$dir" merge-base "origin/$base" HEAD)" "$(bash "$REVIEWED" patch "$repo" "$n")")
  [[ $out == *" $(field clean) high:0" ]] || send_back "review: the clean round does not cover ${head:0:7}"
  latest=$(git -C "$dir" rev-parse "origin/$base")
  bash "$CHECKS" status "$head" "$latest" >/dev/null || out=$(bash "$CHECKS" run "$dir" "$base" 2>&1) || send_back "checks: $out"
  case "$(bash "$PLUGIN_ROOT/skills/check-pr/ci.sh" wait "$repo" "$n" "$head")" in pass|none) ;; *) send_back "ci: GitHub's checks are not green at ${head:0:7}" ;; esac
  bash "$ASKS" meet "$(field ask)" "$CONDITION" "$repo#$n" --dir "$dir" --sha "$head" \
    --evidence "land: round $(field round) was clean and the repo's own checks pass at ${head:0:7}" >&2 || fail "push: the ask cannot be met"
  echo "ready $head"
}

finish() {
  [ "$(pr_view | jq -r .state)" = MERGED ] || fail "$repo#$n is not merged"
  bash "$ASKS" satisfy "$(field ask)" --dir "$dir" --evidence "$repo#$n merged by land" >&2
  [ "$(field made)" != true ] || git -C "$(field main)" worktree remove "$dir" || echo "kept $dir"
  rm -f "$state"
  echo "finished $repo#$n"
}

report() {
  local f
  for f in "$STORE/${repo//\//_}_"*.json; do
    [ ! -f "$f" ] || jq -r --arg asks "$ASKS" '"#\(.pr) \(if .stop then "stopped: \(.stop)" elif .clean then "clean at \(.clean[0:7])" else "in progress" end) · round \(.round) · \(.dir)",
      (.findings[] | "  \(if .open then "open" else "fixed" end) \(.severity) \(.file):\(.line) \(.issue)"),
      (.low[] | "  low \(.file):\(.line) \(.issue)"),
      (if .stop then "  to merge it anyway: bash \($asks) withdraw \(.ask) --dir \(.main) --evidence \"<your words>\"" else empty end)' "$f"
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
repo=$(origin_repo "$dir") n=${1:-}
[ "$cmd" != report ] || { report; exit; }
[[ $n =~ ^[0-9]+$ ]] || usage
state="$STORE/${repo//\//_}_$n.json"
[ "$cmd" != start ] || { start "$2"; exit; }
[ -f "$state" ] || refuse "land.sh start $repo#$n first"
[ -z "$(field stop)" ] || [ "$cmd" = finish ] || refuse "$(field stop)"
dir=$(field dir)
"$cmd"
