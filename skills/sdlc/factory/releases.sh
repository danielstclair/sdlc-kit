# shellcheck shell=bash
# Releases asked for in plain words, sourced by run.sh. The chef reads each message and records what it means with
# `intent`; this file decides what follows. $H/intents.jsonl has a line per message sorted. A run may be released while the
# newest word about it is a release, said after the run last stopped for the user (`lapsed`). A hold said to the chef covers
# every run until the user turns the merge setting on again. $H/release/<KEY> holds the
# message acted on and when the wait announced for it is over (`due`, null while a check blocks the merge).
WINDOW="${SDLC_FACTORY_RELEASE_WINDOW:-120}"
QUEUE_GRACE="${SDLC_FACTORY_QUEUE_GRACE:-60}"
CONCERNS='def concerns($k; $d): .from == "user" and ((.key == $k and .dir == $d) or .key == "chef"
  or (.text | test("(^|[^A-Za-z0-9-])\($k)([^0-9]|$)"; "i")));'
mkdir -p "$H/release"
touch "$H/intents.jsonl"

record_intent() {
  jq -cn --arg key "$1" --arg id "$2" --arg intent "$3" --arg quote "$4" \
    '{key: $key, id: ($id | sub("^0+(?=.)"; "") | tonumber), intent: $intent, quote: $quote, at: now}' >> "$H/intents.jsonl"
}

last_word() {
  jq -sc --arg k "$1" '(map(select(.key == $k and .intent == "lapsed").id) | max // 0) as $lapsed
    | (map(select(.key == "chef" and .intent == "lapsed").id) | max // 0) as $lifted
    | [.[] | select((.key == $k or (.key == "chef" and .id > $lifted)) and (.intent | IN("release", "hold", "cancel", "unclear")))]
    | max_by([.id, .intent != "release"]) // empty
    | select(.intent != "release" or .id > $lapsed)' "$H/intents.jsonl"
}

asked_to_release() { [ "$(last_word "$1" | jq -r .intent)" = release ]; }

held() { last_word "$1" | jq -er 'select(.intent != "release") | "the last word on it is \(.quote | tojson) (\(.intent))"
  + (if .key == "chef" then ", said of all runs: /sdlc merge on lifts it" else "" end)'; }

stop_countdown() { rm -rf "${H:?}/release/${1:?}" "${H:?}/release/.${1:?}".*; }

forget_release() {
  record_intent "$1" "$(wc -l < "$H/messages.jsonl" | tr -d ' ')" lapsed ""
  stop_countdown "$1"
}

intent() {
  local key=${1:-} kind=${2:-} quote=${3:-} message run rc=0
  case "$kind" in release|hold|cancel|answer|unclear) ;; *) quote= ;; esac
  [ -n "$key" ] && [[ $quote == *[![:space:]]* ]] || { echo "usage: run.sh intent KEY|chef release|hold|cancel|answer|unclear \"<exact quote>\"" >&2; return 2; }
  [ "$key" = chef ] || in_queue "$key" || { echo "$key has no run" >&2; return 1; }
  [ "$key $kind" != "chef release" ] || { echo "name the run to release: one call for each" >&2; return 1; }
  message=$(jq -sc --arg k "$key" --arg d "$(dir_of "$key")" --arg q "$quote" --arg intent "$kind" "$CONCERNS"'
    [.[] | select(.from == "user" and (.text | contains($q)) and ($intent != "release" or concerns($k; $d)))] | last // empty' "$H/messages.jsonl")
  [ -n "$message" ] || { echo "no message from the user about $key says that: quote it exactly" >&2; return 1; }
  record_intent "$key" "$(jq -r .id <<<"$message")" "$kind" "$quote"
  case "$kind" in
    release)
      asked_to_release "$key" || { echo "$key is not to be released: $(held "$key" || echo "that was said before the run last stopped, ask again")"; return 1; } ;;
    hold|cancel|unclear)
      for run in $([ "$key" = chef ] && cut -f1 "$H/queue" || echo "$key"); do
        stop_countdown "$run"
        [ -z "$(run_field "$run" enqueued)" ] || leave_queue "$run" || rc=1
      done
      write_state ;;
  esac
  echo "$key $kind, from: $(jq -c .text <<<"$message")"
  return $rc
}

leave_queue() {
  local pr id out
  pr=$(pr_of "$1")
  id=$(gh pr view "$pr" --json id --jq .id 2>/dev/null)
  if out=$(gh api graphql -f query='mutation($id:ID!){dequeuePullRequest(input:{id:$id}){mergeQueueEntry{id}}}' -f id="$id" 2>&1); then
    merge_run "$1" '.enqueued = null | .ejected = now'
    echo "$1 is out of the merge queue"
  else
    echo "$1 IS STILL IN THE MERGE QUEUE and may merge: take $pr out on GitHub ($out)"
    return 1
  fi
}

lapsed_at() { jq -s --arg k "$1" 'map(select(.key == $k and .intent == "lapsed").id) | max // 0' "$H/intents.jsonl"; }

unsorted_message() {
  jq -rn --slurpfile m "$H/messages.jsonl" --slurpfile i "$H/intents.jsonl" --arg k "$1" --arg d "$(dir_of "$1")" --argjson since "$2" "$CONCERNS"'
    ($i | map(.id)) as $sorted
    | [$m[] | select(concerns($k; $d))
        | .id |= (sub("^0+(?=.)"; "") | tonumber) | .id as $id | select($id > $since and ($sorted | index($id) | not))][0] // empty
    | .text | tojson'
}

announced_releases() {
  local f
  for f in "$H/release"/*; do
    [ ! -e "$f" ] || jq -r --arg key "$(basename "$f")" 'select(.due != null) | $key' "$f"
  done
}

due_releases() {
  local f
  for f in "$H/release"/*; do
    [ ! -e "$f" ] || jq -r --arg key "$(basename "$f")" 'select(.due != null and .due <= now) | $key' "$f"
  done
}

countdown() { jq -nc --argjson id "$2" --argjson due "$3" '{id: $id, due: $due}' > "$H/release/.$1.$$" && mv "$H/release/.$1.$$" "$H/release/$1"; }
clock() { jq -rn --argjson t "$1" '$t | strflocaltime("%H:%M:%S")'; }

announce() {
  local key=$1 due
  due=$(($(date +%s) + WINDOW))
  countdown "$key" "$2" "$due"
  log_message "$key" factory false "Releasing $key ($3) at $(clock "$due"). Say stop to cancel." >/dev/null
  answered "$key"
  write_state
  echo "announced: releasing $key at $(clock "$due"). run.sh wait wakes you then; run release $key again"
}

release_run() {
  local key=${1:-} pr id head code due newer
  [ "${2:-}" = --now ] || merge_works
  in_queue "$key" || { echo "$key is not queued"; return 1; }
  is_terminal "$(stage_of "$key")" || { echo "$key is still $(stage_of "$key")"; return 1; }
  pr=$(pr_of "$key")
  [ -n "$pr" ] || { echo "$key has no PR"; return 1; }
  [ -z "$(run_field "$key" enqueued)" ] || { echo "$key is already in the merge queue"; return 1; }
  if [ "${2:-}" = --now ]; then
    record_intent "$key" "$(log_message "$key" user false "/sdlc release $key" | jq -r .id)" release "/sdlc release $key"
  fi
  asked_to_release "$key" || { stop_countdown "$key"; echo "not released: $(held "$key" || echo "the user has not said to release $key since it last stopped")"; return 1; }
  id=$(last_word "$key" | jq .id)
  head=$(mergeable_head "$key" "$pr"); code=$?
  if [ $code != 0 ]; then
    countdown "$key" "$id" null
    if [ $code = 2 ] && ! rechecking; then ask_recheck "$key" "$pr" "$head"
    elif [ $code = 3 ]; then ask_review "$key" "$pr" "$head"
    else echo "waiting $key $pr: $head"; fi
    return 1
  fi
  newer=$(unsorted_message "$key" "$id")
  [ -z "$newer" ] || { echo "not released: a newer message is not sorted yet: $newer. Run inbox, then intent"; return 1; }
  if [ "${2:-}" != --now ]; then
    due=$(jq -r --argjson id "$id" 'select(.id == $id) | .due // empty' "$H/release/$key" 2>/dev/null)
    [ -n "$due" ] || { announce "$key" "$id" "$pr"; return 0; }
    [ "$(date +%s)" -ge "$due" ] || { echo "releasing $key at $(clock "$due")"; return 0; }
  fi
  merge_head "$key" "$pr" "$head" || { countdown "$key" "$id" null; return 1; }
  write_state
}

continue_releases() {
  local f key
  for f in "$H/release"/*; do
    key=$(basename "$f")
    [ ! -e "$f" ] || ! hears "$key" 1 || release_run "$key"
  done
}

merge_head() {
  local why
  why=$(merge_pr "$2" "$3" 2>&1) || { echo "waiting $1 $2: $why"; return 1; }
  merged "$1" "$2" "$why"
}

merged() {
  if grep -q '^MODE=queue' <<<"$3"; then
    merge_run "$1" '.enqueued = {at: now, tries: ((.enqueued.tries // 0) + 1)} | .ejected = null'
    forget_release "$1"
    log_message "$1" factory false "in the merge queue: $2" >/dev/null
    echo "queued $1 $2 ($(paste -sd' ' - <<<"$3"))"
    return
  fi
  close_run "$1" "done" "PR merged"
  log_message "$1" factory false "merged $2" >/dev/null
  echo "merged $1 $2 ($3)"
}

check_queue() {
  local key=$1 pr=$2 at tries why head
  read -r at tries < <(jq -r '.enqueued | "\(.at | floor) \(.tries)"' "$H/runs/$key.json")
  [ $(($(date +%s) - at)) -ge "$QUEUE_GRACE" ] || return 0
  [ "$(gh api graphql -f query='query($u:URI!){resource(url:$u){... on PullRequest{isInMergeQueue}}}' -f u="$pr" \
    --jq .data.resource.isInMergeQueue 2>/dev/null)" = false ] || return 0
  [ -z "$(unsorted_message "$key" "$(lapsed_at "$key")")" ] || return 0
  mkdir "$H/release/.$key.$at" 2>/dev/null || return 0
  if [ "$tries" -ge 2 ]; then why="it was put back once already"
  elif why=$(held "$key"); then :
  elif head=$(mergeable_head "$key" "$pr"); then
    log_message "$key" factory false "GitHub took $pr out of the merge queue: putting it back once" >/dev/null
    why=$(merge_head "$key" "$pr" "$head") && { echo "$why"; return 0; }
  else why=$head; fi
  merge_run "$key" '.enqueued = null | .ejected = now'
  log_message "$key" factory true "GitHub took $pr out of the merge queue and it stays out: $why. See the PR for the failed check, then say release it to try again." >/dev/null
  echo "$key left the merge queue: $why"
}
