# shellcheck shell=bash
# Two-way messages for the factory, sourced by run.sh. Every message is a line in $H/messages.jsonl. One for a run or
# the chef also waits as $H/inbox/<KEY|chef>/<id>.new, becomes <id>.json once a chef has read it, and goes away when it
# is answered (`say`, `release`) or handed to a cook (`claim` after `resume`), so a chef that dies in between loses nothing.
# $H/release/<KEY> holds when the user last said to release that run; it stands until the run is merged, cancelled or started
# over, or the user takes it back.
POLL="${SDLC_FACTORY_POLL:-2}"
mkdir -p "$H/inbox" "$H/listen" "$H/resume" "$H/release"
touch "$H/messages.jsonl"

log_message() {
  local id line
  lock
  id=$(printf '%06d' $(($(wc -l < "$H/messages.jsonl") + 1)))
  line=$(jq -cn --arg id "$id" --arg key "$1" --arg from "$2" --argjson question "$3" --arg text "$4" --arg dir "$(dir_of "$1")" \
    '{id: $id, key: $key, dir: $dir, from: $from, question: $question, text: $text, at: now}') && echo "$line" >> "$H/messages.jsonl"
  unlock
  echo "$line"
}

unanswered() { compgen -G "$H/inbox/$1/*" >/dev/null; }

answered() {
  local f
  for f in "$H/inbox/$1"/*.json; do [ ! -e "$f" ] || rm "$f"; done
}

forget_messages() {
  local f
  for f in "$H/inbox/$1"/*; do [ ! -e "$f" ] || rm "$f"; done
}

listener_name() { if [ -n "$1" ]; then echo factory; else echo "${CLAUDE_CODE_SESSION_ID:-any}"; fi; }
listening() { alive "$(cat "$H/listen/$1" 2>/dev/null)"; }

run_field() { jq -r --arg f "$2" '.[$f] // empty' "$H/runs/$1.json" 2>/dev/null; }
attended() { alive "$(run_field "$1" owner)" || session_running "$(run_field "$1" session)"; }

hears() {
  local key=$1 chef=$2 session
  if [ "$key" != chef ]; then
    session=$(run_field "$key" session)
    [ -z "$session" ] || [ "$session" != "${CLAUDE_CODE_SESSION_ID:-}" ] || return 0
    attended "$key" && return 1
    [ -n "$session" ] || is_terminal "$(stage_of "$key")" || [ "$(stage_of "$key")" = queued ] || { [ -z "$chef" ]; return; }
  fi
  [ -n "$chef" ] || [ "$(mode)" = off ]
}

route() {
  local stage
  [ "$1" != chef ] || { echo chef; return; }
  stage=$(stage_of "$1")
  if is_terminal "$stage"; then echo ended
  elif [ "$stage" = queued ] || [ "$stage" = at-the-pass ]; then echo held
  elif [ "$stage" = preflight ] && needs_scoping "$1" && [ "$(scoped "$1")" = scope ]; then echo held
  elif live "$1"; then echo live
  else echo held; fi
}

send() {
  local key=${1:-} text name
  [ -n "$key" ] || { echo "usage: run.sh send KEY|chef \"text\" (or the text on stdin)" >&2; return 2; }
  shift
  text="$*"
  [ -n "$text" ] || [ -t 0 ] || text=$(cat)
  [[ $text == *[![:space:]]* ]] || { echo "nothing to send to $key" >&2; return 2; }
  [ "$key" = chef ] || in_queue "$key" || { echo "$key has no run to message (runs: $(cut -f1 "$H/queue" | paste -sd' ' -)). To talk to the factory itself: send chef" >&2; return 1; }
  mkdir -p "$H/inbox/$key"
  log_message "$key" user false "$text" > "$H/inbox/$key/.tmp.$$"
  mv "$H/inbox/$key/.tmp.$$" "$H/inbox/$key/$(jq -r .id "$H/inbox/$key/.tmp.$$").new"
  note_release_word "$key" "$text"
  write_state
  name=factory
  if [ "$key" != chef ] && attended "$key" && [ "$(batch_of "$key")" != "$FACTORY" ]; then name=$(run_field "$key" session); fi
  if listening "${name:-any}"; then echo "sent to $key: its chef is listening. The reply shows in /sdlc status"
  elif [ "$name" != factory ]; then echo "sent to $key: the session running it reads it at its next step"
  elif [ "$(mode)" != off ] && chef_running; then echo "sent to $key: the factory reads it at its next tick, within 15 minutes"
  else echo "saved for $key, but nothing is running to read it: /sdlc on, or /sdlc resume in a session, picks it up"; fi
}

inbox() {
  local chef='' dir key route f found=
  [ "${1:-}" != --factory ] || chef=1
  for dir in "$H/inbox"/*/; do
    key=$(basename "$dir")
    unanswered "$key" || continue
    [ "$key" = chef ] || in_queue "$key" || continue
    route=$(route "$key")
    [ "$route" != held ] && hears "$key" "$chef" || continue
    for f in "$dir"*.new; do [ ! -e "$f" ] || mv "$f" "${f%.new}.json"; done
    cat "$dir"*.json | jq -c --arg route "$route" --arg pr "$(pr_of "$key")" '{key, dir, route: $route, pr: $pr, from, text}'
    found=1
  done
  [ -n "$found" ] || echo "no messages"
  listening "$(listener_name "$chef")" || echo "not listening: start run.sh wait${chef:+ --factory} in the background"
}

wait_for_message() {
  local chef='' name f key owner
  [ "${1:-}" != --factory ] || chef=1
  name=$(listener_name "$chef") owner=$(claude_pid)
  ! listening "$name" || { echo "already listening"; return; }
  echo $$ > "$H/listen/$name"
  while [ -z "$owner" ] || alive "$owner"; do
    for f in "$H/inbox"/*/*.new; do
      [ -e "$f" ] || continue
      key=$(basename "$(dirname "$f")")
      [ "$(route "$key")" != held ] && hears "$key" "$chef" || continue
      rm "$H/listen/$name"
      echo "message for $key: run inbox${chef:+ --factory}"
      return
    done
    [ -z "$chef" ] || [ "$(mode)" != off ] || break
    sleep "$POLL"
  done
  rm "$H/listen/$name"
}

say() {
  local from=chef question=false key
  while :; do
    case "${1:-}" in
      --question) question=true; shift ;;
      --from) from=${2:-chef}; shift 2 ;;
      *) break ;;
    esac
  done
  key=${1:-}
  [ -n "$key" ] && [ -n "${2:-}" ] || { echo "usage: run.sh say [--question] [--from cook] KEY|chef \"text\"" >&2; return 2; }
  shift
  log_message "$key" "$from" "$question" "$*" >/dev/null
  answered "$key"
  write_state
}

conversation() {
  jq -r --arg k "$1" --arg d "$(dir_of "$1")" 'select(.key == $k and .dir == $d)
    | "\(.at | floor | todate) \(.from)\(if .question then " asks" else "" end): \(.text)"' "$H/messages.jsonl"
}

messages() {
  if [ -n "${1:-}" ]; then conversation "$1"; return; fi
  jq -r '"\(.at | floor | todate) \(.key) \(.from)\(if .question then " asks" else "" end): \(.text)"' "$H/messages.jsonl" | tail -20
}

note_release_word() {
  local to=$1 text=$2 key
  for key in $(cut -f1 "$H/queue"); do
    [ "$to" = chef ] || [ "$to" = "$key" ] || continue
    case "$(jq -rRs --arg to "$to" --arg key "$key" -f "$PLUGIN_ROOT/skills/sdlc/factory/release-word.jq" <<<"$text")" in
      yes) date +%s > "$H/release/$key" ;;
      no) forget_release "$key" ;;
    esac
  done
}

forget_release() { rm -f "${H:?}/release/${1:?}"; }

asked_to_release() {
  local asked
  asked=$(cat "$H/release/$1" 2>/dev/null) || return 1
  [ "$(stage_of "$1")" = ready ] || jq -e --argjson asked "$asked" '$asked >= ((.ended // 0) | floor)' "$H/runs/$1.json" >/dev/null 2>&1
}
