#!/usr/bin/env bash
# What a review left over: a small GitHub issue for each finding worth doing, one comment for the rest.
# stdin is the verifier's message (agents/verifier.md, mode: follow-ups), ending in its FOLLOW-UPS: line.
#   follow-ups.sh file <owner/repo> <pr> [--print [--follow-up] | --board <repo dir>]  → issues labelled review-follow-up, the rest a comment on the PR;
#       --print writes the tickets to stdout for another tracker instead of opening issues, and there
#       --follow-up says that the PR's own ticket carries the label, which only GitHub tickets show by themselves
#       --board <repo dir> also puts each issue on that repo's project board (sdlc/board.sh), when it has one
#   follow-ups.sh split <owner/repo> <issue> [--board <repo dir>] → the same for an old issue that bundles many, then closes it
#   follow-ups.sh list <owner/repo>                 → the open issues that still bundle many: number, title
# A PR that itself came from a follow-up opens an issue only for a serious finding, labelled follow-up-of-follow-up too.
# A rerun opens nothing twice. Exit 1: stdin could not be read, or not everything was written; nothing is closed then.
set -uo pipefail
LABEL=review-follow-up AGAIN=follow-up-of-follow-up ITEM='^[[:space:]]*([-*]|[0-9]+[.)]) +'
usage() { sed -n '2,11p' "$0" | cut -c3- >&2; exit 2; }
say() { jq -r "$@" <<<"$calls"; }

read_calls() {
  calls=$(sed -n 's/^FOLLOW-UPS:[[:space:]]*//p' | tail -1 | jq -ce 'select(type == "array" and all(.[];
    (.call | IN("ticket", "note", "drop")) and ([.item, .why] | all(type == "string" and length > 0))
    and (.call != "ticket" or ([.title, .fix, .check] | all(type == "string" and length > 0)))))' 2>/dev/null) && [ -n "$calls" ] \
    || { echo "follow-ups: no readable FOLLOW-UPS: line, nothing filed" >&2; exit 1; }
}

born_from_follow_up() {
  local parents parent labels
  [ -z "$again" ] || return 0
  parents=$(gh pr view "$2" --repo "$1" --json headRefName,closingIssuesReferences \
    --jq '[(.headRefName | capture("^GH-(?<n>[0-9]+)").n), .closingIssuesReferences[].url] | unique[]') || return 2
  for parent in $parents; do
    labels=$(gh issue view "$parent" --repo "$1" --json labels --jq '.labels[].name') || return 2
    ! grep -qx "$LABEL" <<<"$labels" || return 0
  done
  return 1
}

only_serious() {
  calls=$(jq -c 'map(if .call == "ticket" and .serious != true then .call = "note" else . end)' <<<"$calls")
}

ticket_body() {
  jq -r --arg repo "$1" --arg from "$2" '"## Context\n\(.item)\n\n\(.why)\n\nRaised in #\($from).\n\n## Goal\n\(.fix)\n\n## Acceptance criteria\nAC1 — \(.check)\n- Verified by: unit\n\n## Testing\nT1 [AC1 · unit] \(.check)\n\n## Pointers\n- Repo: \($repo)\n- Files: \(.item | split(" · ")[0])"'
}

put_on_board() {
  local out
  [ -n "$board" ] || return 0
  out=$(bash "$(dirname "$0")/../sdlc/board.sh" "$board" add "$1" 2>&1) || { echo "follow-ups: $1 is filed but not on the board: $(tail -1 <<<"$out")" >&2; return 0; }
  [ "$out" = "no board" ] || echo "$out"
}

file_tickets() {
  local repo=$1 from=$2 known title ticket url labels=(--label "$LABEL")
  [ "$(say 'map(select(.call == "ticket")) | length')" != 0 ] || return 0
  known=$(gh issue list --repo "$repo" --label "$LABEL" --state all --limit 1000 --json title,body,url) \
    || { echo "follow-ups: cannot list the issues of $repo" >&2; return 1; }
  gh label create "$LABEL" --repo "$repo" --description "Left over from a review" >/dev/null 2>&1
  if [ -n "$again" ]; then
    gh label create "$AGAIN" --repo "$repo" --description "Left over from the review of a follow-up" >/dev/null 2>&1
    labels+=(--label "$AGAIN")
  fi
  while IFS= read -r ticket; do
    title=$(jq -r .title <<<"$ticket")
    url=$(jq -r --arg t "$title" --arg from "Raised in #$from." 'first(.[] | select(.title == $t and (.body | contains($from))) | .url) // empty' <<<"$known")
    if [ -z "$url" ]; then
      url=$(ticket_body "$repo" "$from" <<<"$ticket" | gh issue create --repo "$repo" --title "$title" "${labels[@]}" --body-file -) \
        || { echo "follow-ups: not filed: $title" >&2; return 1; }
    fi
    echo "filed $url"
    put_on_board "$url"
    filed+="- $url $title"$'\n'
  done < <(say -c '.[] | select(.call == "ticket")')
}

summary() {
  local notes dropped
  notes=$(say '.[] | select(.call == "note") | "- \(.item): \(.why)"')
  dropped=$(say '.[] | select(.call == "drop") | "- \(.item): \(.why)"')
  [ -z "$filed" ] || printf 'Worth a ticket of its own:\n%s\n' "$filed"
  [ -z "$notes" ] || printf 'True but minor, no issue:\n%s\n\n' "$notes"
  [ -z "$dropped" ] || printf 'Dropped:\n%s\n' "$dropped"
}

comment() {
  local text
  text=$(summary)
  [ -n "$text" ] || return 0
  gh "$1" comment "$3" --repo "$2" --body-file - >/dev/null <<<"Left over from the review"$'\n\n'"$text" \
    || { echo "follow-ups: could not comment on #$3" >&2; return 1; }
}

top_items() {
  grep -E "$ITEM" | expand | awk '{ match($0, /^[[:space:]]*/); if (NR == 1 || RLENGTH < least) least = RLENGTH; line[NR] = $0; depth[NR] = RLENGTH }
    END { for (i = 1; i <= NR; i++) if (depth[i] < least + 2) print line[i] }'
}

counts() { say '"notes \(map(select(.call == "note")) | length), dropped \(map(select(.call == "drop")) | length)"'; }

file() {
  local ticket
  read_calls
  born_from_follow_up "$1" "$2"
  case $? in
    0) again=1; only_serious ;;
    2) echo "follow-ups: cannot tell whether #$2 came from a follow-up, nothing filed" >&2; exit 1 ;;
  esac
  if [ "${3:-}" = --print ]; then
    while IFS= read -r ticket; do
      printf '# %s\nLabels: %s\n\n' "$(jq -r .title <<<"$ticket")" "$LABEL${again:+, $AGAIN}"
      ticket_body "$1" "$2" <<<"$ticket"
      filed+="- $(jq -r .title <<<"$ticket")"$'\n'
    done < <(say -c '.[] | select(.call == "ticket")')
  else
    file_tickets "$1" "$2" || exit 1
  fi
  comment pr "$1" "$2" || exit 1
  counts
}

split() {
  local body items
  read_calls
  body=$(gh issue view "$2" --repo "$1" --json body --jq .body) || { echo "follow-ups: cannot read #$2" >&2; exit 1; }
  items=$(grep -cE "$ITEM\[ \]" <<<"$body")
  [ "$items" != 0 ] || items=$(top_items <<<"$body" | grep -cvE "$ITEM\[[xX]\]")
  grep -qE "$ITEM" <<<"$body" || { echo "follow-ups: #$2 has no list of items, nothing filed" >&2; exit 1; }
  [ "$(say length)" -ge "$items" ] \
    || { echo "follow-ups: #$2 has $items items and only $(say length) were judged, nothing filed" >&2; exit 1; }
  file_tickets "$1" "$2" || exit 1
  comment issue "$1" "$2" || exit 1
  gh issue close "$2" --repo "$1" --reason completed >/dev/null || exit 1
  echo "closed #$2"
  counts
}

list() {
  gh issue list --repo "$1" --state open --limit 1000 --json number,title,labels \
    --jq ".[] | select((.title | startswith(\"Follow-ups from \")) and all(.labels[]; .name != \"$LABEL\")) | \"\(.number)\t\(.title)\""
}

calls='' again='' filed='' board=''
case "${1:-} $# ${4:-}${5:+ $5}" in
  "file 3 "|"file 4 --print") file "$2" "$3" "${4:-}" ;;
  "file 5 --print --follow-up") again=1; file "$2" "$3" "${4:-}" ;;
  "file 5 --board "*) board=$5; file "$2" "$3" ;;
  "split 3 ") split "$2" "$3" ;;
  "split 5 --board "*) board=$5; split "$2" "$3" ;;
  "list 2 ") list "$2" ;;
  *) usage ;;
esac
