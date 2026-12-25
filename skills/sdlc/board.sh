#!/usr/bin/env bash
#   board.sh <repo dir> ready <label> [unlabelled]     → keys (GH-<n>) of this repo's open issues with <label> in the board's ready
#                                                        column, by the board's Priority, then oldest; draft cards there go to stderr
#                                                        (`unlabelled`: the ones without <label>, no drafts)
#   board.sh <repo dir> move <GH-n> start|review|done  → moves the issue's card, only ever forward, and prints where it is
#   board.sh <repo dir> add <issue url|GH-n|n>         → puts this repo's issue on the board, in Backlog or else the ready column when
#                                                        the board gives it no column itself; a card already there stays where it is
#   The board is `github.project` ("owner/number") in the repo's sdlc config (config.sh); the ready column is `github.ready`
#   (a name, or a list of names), else Todo, To Do or Ready. No board configured: prints "no board", exit 0.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

usage() { echo "usage: board.sh <repo dir> ready <label> [unlabelled] | move <GH-n> start|review|done | add <issue url|GH-n|n>" >&2; exit 2; }
fail() { echo "board.sh: $1" >&2; exit 1; }

[ $# -ge 3 ] || usage
dir=$1 action=$2
setting() { bash "$(dirname "$0")/config.sh" "$dir" "$1"; }
project=$(setting .github.project)
[ -n "$project" ] || { echo "no board"; exit 0; }
[[ $project =~ ^([^/]+)/([0-9]+)$ ]] || fail "github.project must be \"owner/number\", got \"$project\""
owner=${BASH_REMATCH[1]} board=${BASH_REMATCH[2]}
repo=$(git -C "$dir" remote get-url origin 2>/dev/null | sed -E 's#\.git/?$##; s#^.*[:/]([^/]+/[^/]+)$#\1#')
[ -n "$repo" ] || fail "$dir has no origin"

fields=$(gh project field-list "$board" --owner "$owner" --format json -L 100 2>&1) && jq -e .fields >/dev/null 2>&1 <<<"$fields" \
  || fail "cannot read project $project: $fields"

# column <jq test on the name, lowercased with spaces and punctuation dropped> → the first matching Status option
column() {
  jq -r "def plain: ascii_downcase | gsub(\"[^a-z0-9]\"; \"\");
    first(.fields[] | select(.name == \"Status\") | .options[].name | select(plain | $1)) // empty" <<<"$fields"
}

items() {
  local out
  out=$(gh project item-list "$board" --owner "$owner" --format json -L 1000 --query "$1" 2>&1) && jq -e .items >/dev/null 2>&1 <<<"$out" \
    || fail "cannot list project $project: $out"
  echo "$out"
}

card_of() {
  local card
  # shellcheck disable=SC2016
  card=$(gh api graphql -f o="${repo%/*}" -f r="${repo#*/}" -F n="$1" \
    -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){projectItems(first:50){nodes{project{number owner{... on User{login} ... on Organization{login}}} status:fieldValueByName(name:"Status"){... on ProjectV2ItemFieldSingleSelectValue{name}}}}}}}' 2>&1) \
    && jq -e .data.repository.issue >/dev/null 2>&1 <<<"$card" || fail "cannot read $repo#$1: $card"
  jq -c --arg o "$owner" --argjson b "$board" 'first(.data.repository.issue.projectItems.nodes[]
    | select(.project.number == $b and (.project.owner.login | ascii_downcase) == ($o | ascii_downcase))) // empty' <<<"$card"
}

place() {
  local out
  out=$(gh project item-edit "$board" --owner "$owner" --url "https://github.com/$repo/issues/$1" --field Status --value "$2" 2>&1) \
    || fail "cannot move GH-$1 to $2: $out"
  echo "GH-$1 is in $2"
}

ready_columns() {
  local ready
  ready=$(setting '[.github.ready // empty] | flatten | map(select(. != "") | ascii_downcase)')
  [ "$ready" != "[]" ] || ready=$(jq -nc --arg c "$(column 'IN("todo", "ready")')" '[$c | select(. != "") | ascii_downcase]')
  echo "$ready"
}

case "$action" in
  ready)
    ready=$(ready_columns)
    [ "$ready" != "[]" ] || fail "project $project has no Todo or Ready column; name it in github.ready"
    without=
    [ "${4:-}" != unlabelled ] || without=-
    cards=$(items "is:issue is:open ${without}label:\"$3\"") || exit 1
    jq -r --arg repo "$repo" --argjson ready "$ready" --argjson f "$fields" '
      ([$f.fields[] | select(.name == "Priority") | .options[]?.name] | to_entries | map({(.value): .key}) | add // {}) as $rank
      | [.items[] | select(.status // "" | ascii_downcase | IN($ready[]))
          | select(.content.type == "Issue" and (.content.repository | ascii_downcase) == ($repo | ascii_downcase))]
      | sort_by($rank[.priority // ""] // 1000, .content.number)[] | "GH-\(.content.number)"' <<<"$cards"
    [ -z "$without" ] || exit 0
    drafts=$(items "is:draft") || exit 0
    jq -r --argjson ready "$ready" '.items[] | select(.status // "" | ascii_downcase | IN($ready[]))
      | "skip draft card \"\(.title)\": convert it to an issue and label it"' <<<"$drafts" >&2
    ;;
  move)
    [[ $3 =~ ^GH-([0-9]+)$ ]] || usage
    n=${BASH_REMATCH[1]}
    case "${4:-}" in
      start) target=$(column 'IN("inprogress", "doing", "inwork", "started")') ;;
      review) target=$(column 'contains("review")') ;;
      done) target=$(column 'IN("done", "completed", "complete", "closed")') ;;
      *) usage ;;
    esac
    card=$(card_of "$n") || exit 1
    [ -n "$card" ] || { echo "$3 is not on project $project"; exit 0; }
    now=$(jq -r '.status.name // empty' <<<"$card")
    [ -n "$target" ] || { echo "$3 stays in ${now:-no column}: no column for $4"; exit 0; }
    if jq -e --arg now "$now" --arg target "$target" '[.fields[] | select(.name == "Status") | .options[].name] | (index($now) // -1) >= index($target)' >/dev/null <<<"$fields"; then
      echo "$3 is in $now"
      exit 0
    fi
    place "$n" "$target"
    ;;
  add)
    url="https://github.com/$repo/issues/"
    n=${3#GH-} n=${n#\#}
    [[ $n != http* ]] || { grep -qiE "^${url//./[.]}[0-9]+/?(#.*)?$" <<<"$n" || fail "$3 is not an issue of $repo"; n=${n%%#*} n=${n%/} n=${n##*/}; }
    [[ $n =~ ^[0-9]+$ ]] || usage
    card=$(card_of "$n") || exit 1
    if [ -z "$card" ]; then
      out=$(gh project item-add "$board" --owner "$owner" --url "$url$n" 2>&1) || fail "cannot add GH-$n to project $project: $out"
      card=$(card_of "$n") || exit 1
    fi
    now=$(jq -r '.status.name // empty' <<<"$card")
    [ -z "$now" ] || { echo "GH-$n is in $now"; exit 0; }
    target=$(column 'IN("backlog")')
    [ -n "$target" ] || target=$(jq -r --argjson ready "$(ready_columns)" 'first(.fields[] | select(.name == "Status") | .options[].name | select(ascii_downcase == $ready[0])) // empty' <<<"$fields")
    [ -n "$target" ] || { echo "GH-$n is on project $project, in no column"; exit 0; }
    place "$n" "$target"
    ;;
  *) usage ;;
esac
