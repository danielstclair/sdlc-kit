# shellcheck shell=bash
# A ticket too big for one PR becomes sub-issues that run one after the other, sourced by run.sh. The deep pass plans the
# parts, `split KEY@DIR` files them, and they run on the approval of the ticket they came from: cancel or close that one
# and the parts still queued go too. Once every part is done the ticket is closed. The plan is on disk before the first issue is filed, so a cut-off split goes on where
# it stopped. A part is never split again.
PARTS_MAX=8
PART_LABEL=factory-part
PART='<!-- sdlc-factory: part'

parts_dir() { echo "$(scope_path "$1" "$2").parts"; }

split_planned() {
  needs_scoping "$1" && [ "$(verdict_of "$1")" = split ] || return 1
  [ -s "$(parts_dir "$1" "$(dir_of "$1")")/filed" ] || [ -n "$(scope_of "$1" "$(dir_of "$1")")" ]
}

plan_split() {
  local key=$1 dir=$2 deep=$3 verdict=$4 parts why='' count body
  parts=$(parts_dir "$key" "$dir")
  rm -rf "${parts:?}"
  mkdir -p "$parts"
  awk -v d="$parts" '/^SCOPE:/ { file = "" } /^# Part [0-9]+: / { file = d "/" ++n ".md"; sub(/^# Part [0-9]+: /, "") } file { print > file }'
  count=$(find "$parts" -name '*.md' | wc -l | tr -d ' ')
  if [ "$deep" != true ]; then why="it needs a deeper look first"
  elif [[ $key != GH-* ]]; then why="only GitHub tickets are split by the factory"
  elif [ "$count" -lt 2 ] || [ "$count" -gt $PARTS_MAX ]; then why="it would take $count parts, and the factory files 2 to $PARTS_MAX"
  elif ! body=$(gh issue view "${key#GH-}" --repo "$(origin_repo "$dir")" --json body --jq .body 2>/dev/null); then why="the issue could not be read"
  elif grep -qF "$PART" <<<"$body"; then why="it is itself a part of a bigger ticket"; fi
  jq -c --arg why "$why" --arg titles "$(for n in $(seq "$count"); do echo "$n. $(head -1 "$parts/$n.md")"; done)" \
    '.questions = ["Too big for one PR. Proposed parts: " + ($titles | split("\n") | join(" "))]
      | if $why == "" then . else .verdict = "detail" | .why = "too big for one PR, and not split: " + $why end' <<<"$verdict"
}

stop_split() {
  finish "$1" <<<"SDLC-HANDOFF: $(jq -cn --arg b "$2" --arg f "$3" '{pr: "", ci: "none", ticket: {moved: true}, blockers: [{blocker: $b, fix: $f}]}')"
}

split_ticket() {
  local key=${1%%@*} dir=${1#*@} n=0 number repo parent parts filed out previous='' keys=''
  claimed_from "$key" "$dir" && split_planned "$key" || { echo "$key has no split to file"; return 1; }
  repo=$(origin_repo "$dir") parent=${key#GH-} parts=$(parts_dir "$key" "$dir")
  out=$(gh issue view "$parent" --repo "$repo" --json state,labels --jq 'if .state == "OPEN" and any(.labels[]; .name == "'"$LABEL"'") then "approved" else "withdrawn" end' 2>&1)
  [ "$out" != withdrawn ] || { stop_split "$key" "not split: the issue is closed or no longer labelled $LABEL" "label it again, then /sdlc retry $key"; return; }
  [ "$out" = approved ] || { stop_split "$key" "not split: $(tail -1 <<<"$out")" "/sdlc retry $key"; return; }
  ! repo_denies "$dir" "gh issue create" || { stop_split "$key" "not split: the repo's rules deny gh issue create" "split it yourself: $(jq -r '.questions[0]' "$(scope_path "$key" "$dir").json")"; return; }
  # shellcheck disable=SC2016
  filed=$(gh api graphql -f o="${repo%/*}" -f r="${repo#*/}" -F n="$parent" \
    -f query='query($o: String!, $r: String!, $n: Int!) { repository(owner: $o, name: $r) { issue(number: $n) { subIssues(first: 100) { nodes { number body } } } } }' 2>&1) \
    && jq -e .data.repository.issue.subIssues.nodes <<<"$filed" >/dev/null 2>&1 || { stop_split "$key" "not split: the issue's sub-issues could not be read" "/sdlc retry $key"; return; }
  gh label create "$PART_LABEL" --repo "$repo" --description "A part the factory split off a bigger ticket" >/dev/null 2>&1
  while [ -f "$parts/$((n + 1)).md" ]; do
    n=$((n + 1))
    number=$(awk -v n="$n" '$1 == n { print $2 }' "$parts/filed" 2>/dev/null)
    [ -n "$number" ] || number=$(jq -r --arg m "$PART $n of $key -->" 'first(.data.repository.issue.subIssues.nodes[] | select(.body | contains($m)).number) // empty' <<<"$filed")
    if [ -z "$number" ]; then
      out=$({
        sed 1d "$parts/$n.md"
        printf '\nPart of #%s\n%s\n%s %s of %s -->\n' "$parent" "${previous:+Blocked by #$previous}" "$PART" "$n" "$key"
      } | gh issue create --repo "$repo" --title "$(head -1 "$parts/$n.md")" --label "$PART_LABEL" --parent "$parent" --body-file - 2>&1)
      number=$(sed -nE 's#^https://.*/issues/([0-9]+)$#\1#p' <<<"$out" | tail -1)
      [ -n "$number" ] || { stop_split "$key" "the split stopped at part $n: $(tail -1 <<<"$out")" "/sdlc retry $key goes on where it stopped"; return; }
    fi
    grep -qx "$n $number" "$parts/filed" 2>/dev/null || echo "$n $number" >> "$parts/filed"
    previous=$number keys+=" GH-$number"
  done
  merge_run "$key" '.parts = ($keys | split(" ") | map(select(. != ""))) | .ended = now | .stage = "split" | .blockers = [] | .continue = null' --arg keys "$keys"
  echo split > "$H/stage/$key"
  disarm "$key"
  unstrike "$key"
  queue_parts "$key"
  echo "$key split into$keys"
  settle_run "$key"
}

parts_of() { jq -r '.parts // [] | .[]' "$H/runs/$1.json" 2>/dev/null; }

queue_parts() {
  local part dir
  dir=$(dir_of "$1")
  for part in $(parts_of "$1"); do seen "$part" "$dir" || enqueue_as "$FACTORY" "$part@$dir"; done
}

queue_all_parts() {
  local key
  for key in $(factory_keys); do [ "$(stage_of "$key")" != split ] || queue_parts "$key"; done
}

drop_parts() {
  local part
  for part in $(parts_of "$1"); do
    [ "$(dir_of "$part")" = "$(dir_of "$1")" ] || continue
    if [ "$(stage_of "$part")" = queued ]; then close_run "$part" cancelled "$1 was cancelled or closed"; echo "cancelled $part, a part of $1"
    elif ! is_terminal "$(stage_of "$part")"; then echo "$part, a part of $1, is still running: /sdlc cancel $part stops it"; fi
  done
}

reconcile_split() {
  local key=$1 dir part state dropped=
  dir=$(dir_of "$key")
  state=$(ticket_state "$key" "$dir")
  case "$state" in
    "done"|cancelled) drop_parts "$key"; close_run "$key" "$state" "ticket closed" ;;
    open)
      for part in $(parts_of "$key"); do
        case "$(ticket_state "$part" "$dir")" in "done") ;; cancelled) dropped+=" #${part#GH-}" ;; *) return ;; esac
      done
      if [ -n "$dropped" ]; then close_run "$key" "done" "every part is closed,$dropped as not planned: close #${key#GH-} if nothing is left to do"
      elif repo_denies "$dir" "gh issue close ${key#GH-}"; then close_run "$key" "done" "every part is done: close #${key#GH-}"
      else
        gh issue close "${key#GH-}" --repo "$(origin_repo "$dir")" --comment "Done in $(parts_of "$key" | sed 's/GH-/#/' | paste -sd, - | sed 's/,/, /g')." >/dev/null 2>&1 || return
        close_run "$key" "done" "every part is done"
      fi ;;
    *) return ;;
  esac
  echo "$key $(stage_of "$key"): $(run_field "$key" closed_by)"
}
