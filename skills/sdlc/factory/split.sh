# shellcheck shell=bash
# A ticket too big for one PR becomes sub-issues that run one after the other, sourced by run.sh. The deep pass plans the
# parts, `split KEY@DIR` files them, and they run on the approval of the ticket they came from: cancel or close that one
# and the parts still queued go too. Once every part is done the ticket is closed. The plan is on disk before the first
# issue is filed, so a cut-off split goes on where it stopped. A part is never split again. Parts whose acceptance criteria
# are, line for line, those of the ticket need no question; any other plan is asked about with its
# checksum, and only a last word of the user that is `yes <checksum>` files it, exactly as it was asked.
PARTS_MAX=8
PART_LABEL=factory-part
TAKEN_BACK='was cancelled or closed'
PART='<!-- sdlc-factory: part'

parts_dir() { echo "$(scope_path "$1" "$2").parts"; }

split_planned() {
  needs_scoping "$1" && [ "$(verdict_of "$1")" = split ] || return 1
  parts_filed "$1" || [ -n "$(scope_of "$1" "$(dir_of "$1")")" ]
}

parts_filed() { [ -s "$(parts_dir "$1" "$(dir_of "$1")")/filed" ]; }

look_again_instead() {
  local path
  path="$(scope_path "$1" "$(dir_of "$1")").json"
  jq '.verdict = "detail" | .why = "the look before this one wanted to split it"' "$path" > "$path.tmp" && mv "$path.tmp" "$path"
}

criteria() {
  tr -d '\r' | awk '
    /^[[:space:]]*```/ { fenced = !fenced }
    !fenced && /^#+ / { level = index($0, " ") - 1; if (inside && level <= own) inside = 0 }
    !inside && !fenced && tolower($0) ~ /^[#* ]*acceptance criteria[:* ]*$/ { inside = 1; own = ($0 ~ /^#/) ? level : 7; next }
    inside { print }' | sed -E 's/\*\*//g; s/^[[:space:]#>*+-]*//; s/^[0-9]+[.)][[:space:]]+//; s/^\[[ xX]\][[:space:]]*//; s/^AC-?[0-9]+[^[:alnum:]]*//; s/[[:space:]]+/ /g; s/[ .]+$//' \
    | tr '[:upper:]' '[:lower:]' | grep . | sort -u
}

short_list() { head -5 | cut -c1-160 | paste -sd';' - | sed 's/;/; /g'; }

changed_criteria() {
  local before after lost added part
  before=$(without_section /dev/null | criteria)
  after=$(for part in "$1"/*.md; do criteria < "$part"; done | sort -u)
  [ -n "$before" ] || { echo "The ticket has no Acceptance criteria section to compare the parts with. The parts ask for: $(short_list <<<"$after")"; return; }
  lost=$(comm -23 <(echo "$before") <(echo "$after")) added=$(comm -13 <(echo "$before") <(echo "$after"))
  [ -z "$lost" ] || echo "Left out or reworded: $(short_list <<<"$lost")."
  [ -z "$added" ] || echo "New: $(short_list <<<"$added")."
}

plan_approved() {
  local path sum
  path="$(scope_path "$1" "$(dir_of "$1")").json"
  [ "$(verdict_of "$1")" = detail ] && sum=$(jq -er '.asked_split // empty' "$path") || return 1
  jq -es --arg k "$1" --arg d "$(dir_of "$1")" --arg sum "$sum" --argjson at "$(jq .at "$path")" \
    'map(select(.key == $k and .dir == $d and .from == "user" and .at > $at)) | last.text // "" | test("^\\s*yes[\\s,:]+\($sum)[\\s.!]*$"; "i")' "$H/messages.jsonl" >/dev/null
}

file_as_planned() {
  local path
  path="$(scope_path "$1" "$(dir_of "$1")").json"
  jq '.verdict = "split" | .at = now | .asked_split = null' "$path" > "$path.tmp" && mv "$path.tmp" "$path"
  answered "$1"
}

plan_split() {
  local key=$1 dir=$2 deep=$3 verdict=$4 parts why='' count body n titles='' change='' sum=''
  parts=$(parts_dir "$key" "$dir")
  rm -rf "${parts:?}"
  mkdir -p "$parts"
  awk -v d="$parts" '/^SCOPE:/ { file = "" } /^# Part [0-9]+: / { file = d "/" ++n ".md"; sub(/^# Part [0-9]+: /, "") } file { print > file }'
  count=$(find "$parts" -name '*.md' | wc -l | tr -d ' ')
  if [ "$deep" != true ]; then why="it needs a deeper look first"
  elif [[ $key != GH-* ]]; then why="only GitHub tickets are split by the factory"
  elif [ "$count" -lt 2 ] || [ "$count" -gt $PARTS_MAX ]; then why="it would take $count parts, and the factory files 2 to $PARTS_MAX"
  elif ! body=$(gh issue view "${key#GH-}" --repo "$(origin_repo "$dir")" --json body --jq .body 2>/dev/null); then why="the issue could not be read"
  elif grep -qF "$PART" <<<"$body"; then why="it is itself a part of a bigger ticket"
  else
    change=$(changed_criteria "$parts" <<<"$body" | paste -sd' ' -)
    sum=$({ echo "$change"; cat "$parts"/*.md; } | cksum | cut -d' ' -f1)
    [ -z "$change" ] || why="the parts do not ask for exactly what the ticket does"
  fi
  for ((n = 1; n <= count; n++)); do titles+=" $n. $(head -1 "$parts/$n.md")"; done
  jq -c --arg why "$why" --arg titles "$titles" --arg change "$change" --arg sum "$sum" '.questions = ["Too big for one PR." + (if $titles == "" then " How should it be split?" else " Proposed parts:" + $titles end) + (if $change == "" then "" else " " + $change + " Is that right? To have exactly these parts filed, answer \"yes " + $sum + "\"; any other answer has it planned again." end)]
      | (if $change == "" then . else .asked_split = $sum end)
      | if $why == "" then . else .verdict = "detail" | .why = "too big for one PR, and not split: " + $why end' <<<"$verdict"
}

stop_split() {
  claimed_from "$1" "$(dir_of "$1")" || { tell_filed "$1"; return; }
  finish "$1" <<<"SDLC-HANDOFF: $(jq -cn --arg b "$2" --arg f "$3" '{pr: "", ci: "none", ticket: {moved: true}, blockers: [{blocker: $b, fix: $f}]}')"
}

tell_split() {
  log_message "$1" factory false "$2" >/dev/null
  write_state
  echo "$2"
}

tell_filed() {
  local keys
  keys=$(awk '{ printf " GH-%s", $2 }' "$(parts_dir "$1" "$(dir_of "$1")")/filed" 2>/dev/null)
  tell_split "$1" "$1 was cancelled while it was split${keys:+; already filed, close what you do not want:$keys}"
}

name_cancelled() {
  local how
  if in_queue "$2"; then [ "$(dir_of "$2")" = "$3" ] && [ "$(stage_of "$2")" = cancelled ] || return 0; how="/sdlc retry $2"
  else jq -es --arg k "$2" --arg d "$3" 'map(select(.key == $k and .dir == $d)) | last.stage == "cancelled"' "$H/history.jsonl" >/dev/null 2>&1 || return 0; how="/sdlc $2"; fi
  tell_split "$1" "$2 stays cancelled, and the parts after it wait: $how runs it"
}

split_ticket() {
  local key=${1%%@*} dir=${1#*@} n=0 number repo parent parts filed out previous='' keys='' mark left
  claimed_from "$key" "$dir" && split_planned "$key" || { echo "$key has no split to file"; return 1; }
  repo=$(origin_repo "$dir") parent=${key#GH-} parts=$(parts_dir "$key" "$dir")
  out=$(gh issue view "$parent" --repo "$repo" --json state,labels --jq 'if .state == "OPEN" and any(.labels[]; .name == "'"$LABEL"'") then "approved" else "withdrawn" end' 2>&1)
  [ "$out" != withdrawn ] || { stop_split "$key" "not split: the issue is closed or no longer labelled $LABEL" "label it again, then /sdlc retry $key"; return; }
  [ "$out" = approved ] || { stop_split "$key" "not split: $(tail -1 <<<"$out")" "/sdlc retry $key"; return; }
  ! repo_denies "$dir" "gh issue create" || { stop_split "$key" "not split: the repo's rules deny gh issue create" "split it yourself: $(jq -r '.questions[0]' "$(scope_path "$key" "$dir").json")"; return; }
  # shellcheck disable=SC2016
  filed=$(gh api graphql -f o="${repo%/*}" -f r="${repo#*/}" -F n="$parent" \
    -f query='query($o: String!, $r: String!, $n: Int!) { repository(owner: $o, name: $r) { issue(number: $n) { subIssues(first: 100) { nodes { number body state stateReason } } } } }' 2>&1) \
    && jq -e .data.repository.issue.subIssues.nodes <<<"$filed" >/dev/null 2>&1 || { stop_split "$key" "not split: the issue's sub-issues could not be read" "/sdlc retry $key"; return; }
  gh label create "$PART_LABEL" --repo "$repo" --description "A part the factory split off a bigger ticket" >/dev/null 2>&1
  while [ -f "$parts/$((n + 1)).md" ]; do
    n=$((n + 1))
    number=$(awk -v n="$n" '$1 == n { print $2 }' "$parts/filed" 2>/dev/null)
    mark="$PART $n of $key $(cksum < "$parts/$n.md" | cut -d' ' -f1) -->"
    [ -n "$number" ] || number=$(jq -r --arg m "$mark" 'first(.data.repository.issue.subIssues.nodes[] | select(.body | contains($m)).number) // empty' <<<"$filed")
    ! jq -e --arg n "$number" 'any(.data.repository.issue.subIssues.nodes[]; "\(.number)" == $n and .state == "CLOSED" and .stateReason == "NOT_PLANNED")' <<<"$filed" >/dev/null \
      || { stop_split "$key" "not split: part $n, #$number, is closed as not planned" "reopen it, then /sdlc retry $key; or /sdlc cancel $key"; return; }
    if [ -z "$number" ]; then
      claimed_from "$key" "$dir" || break
      out=$({
        sed 1d "$parts/$n.md"
        printf '\nPart of #%s\n%s\n%s\n' "$parent" "${previous:+Blocked by #$previous}" "$mark"
      } | gh issue create --repo "$repo" --title "$(head -1 "$parts/$n.md")" --label "$PART_LABEL" --parent "$parent" --body-file - 2>&1)
      number=$(sed -nE 's#^https://.*/issues/([0-9]+)$#\1#p' <<<"$out" | tail -1)
      [ -n "$number" ] || { stop_split "$key" "the split stopped at part $n: $(tail -1 <<<"$out")" "/sdlc retry $key goes on where it stopped"; return; }
    fi
    grep -qx "$n $number" "$parts/filed" 2>/dev/null || echo "$n $number" >> "$parts/filed"
    previous=$number keys+=" GH-$number"
  done
  lock
  claimed_from "$key" "$dir" || { unlock; tell_filed "$key"; return; }
  merge_run "$key" '.parts = ($keys | split(" ") | map(select(. != ""))) | .ended = now | .stage = "split" | .blockers = [] | .continue = null' --arg keys "$keys"
  echo split > "$H/stage/$key"
  unlock
  disarm "$key"
  unstrike "$key"
  queue_parts "$key"
  [ "$(stage_of "$key")" = split ] || { tell_filed "$key"; return; }
  for number in $keys; do name_cancelled "$key" "$number" "$(dir_of "$key")"; done
  left=$(jq -r --arg m "of $key " --arg p "$PART" --arg keys "$keys " '[.data.repository.issue.subIssues.nodes[] | select((.body | contains($p) and contains($m)) and ("GH-\(.number) " as $k | $keys | contains(" " + $k) | not)) | "#\(.number)"] | join(", ")' <<<"$filed")
  [ -z "$left" ] || tell_split "$key" "left from an earlier plan, close them if they are not needed: $left"
  echo "$key split into$keys$([ "$(mode)" = on ] || echo "; they start once the factory is on")"
  settle_run "$key"
}

not_split() { [ "$(stage_of "$1")" != split ] || { echo "$1 was split: its parts are $(parts_of "$1" | paste -sd' ' -)"; return 1; }; }

parts_of() { jq -r '.parts // [] | .[]' "$H/runs/$1.json" 2>/dev/null; }

queue_parts() {
  local part dir
  dir=$(dir_of "$1")
  for part in $(parts_of "$1"); do
    [ "$(stage_of "$1")" = split ] || break
    if dropped_with "$1" "$part" "$dir"; then
      if in_queue "$part"; then rm -f "${H:?}/runs/$part.json"; set_batch "$part" "$FACTORY"; echo queued > "$H/stage/$part"; else enqueue_as "$FACTORY" "$part@$dir"; fi
    elif ! seen "$part" "$dir"; then enqueue_as "$FACTORY" "$part@$dir"; fi
  done
  [ "$(stage_of "$1")" = split ] || drop_parts "$1"
}

dropped_with() {
  if in_queue "$2"; then [ "$(stage_of "$2")" = cancelled ] && [ "$(dir_of "$2")" = "$3" ] && [ "$(run_field "$2" closed_by)" = "$1 $TAKEN_BACK" ]
  else jq -es --arg k "$2" --arg d "$3" --arg by "$1 $TAKEN_BACK" 'map(select(.key == $k and .dir == $d)) | last.closed_by == $by' "$H/history.jsonl" >/dev/null 2>&1; fi
}

queue_all_parts() {
  local key
  for key in $(cut -f1 "$H/queue"); do [ "$(stage_of "$key")" != split ] || queue_parts "$key"; done
}

drop_parts() {
  local part
  for part in $(parts_of "$1"); do
    [ "$(dir_of "$part")" = "$(dir_of "$1")" ] || continue
    if [ "$(stage_of "$part")" = queued ]; then close_run "$part" cancelled "$1 $TAKEN_BACK"; echo "cancelled $part, a part of $1"
    elif ! is_terminal "$(stage_of "$part")"; then echo "$part, a part of $1, is still running: /sdlc cancel $part stops it"; fi
  done
}

reconcile_split() {
  local key=$1 dir part state dropped=
  dir=$(dir_of "$key")
  state=$(ticket_state "$key" "$dir")
  case "$state" in
    "done"|cancelled) close_run "$key" "$state" "ticket closed"; drop_parts "$key" ;;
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
