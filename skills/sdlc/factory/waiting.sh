# shellcheck shell=bash
# Runs that wait without a slot: for a file, an answer, another ticket or the usage limit; sourced by run.sh.
# park KEY "<question>" | park KEY --on KEY[,KEY...] | limit "<notice>"
LIMIT_PAUSE="${SDLC_FACTORY_LIMIT_PAUSE:-900}"
LIMIT_ERROR='Agent terminated early due to an API error: '
LIMIT_NOTICE="(you.{0,3}ve (hit|reached) your .{0,40}limit|\\[?usage limit (was |is )?reached)"
CUT_OFFS=3

BLOCKED_BY='def blocked_by($k): any(.blockers[]?; "\(.blocker) \(.fix // "")" | test("(^|[^A-Za-z0-9-])(\($k)|\($k | sub("^GH-"; "#")))([^0-9]|$)"));'

scoped_files() { jq -c --arg d "$(dir_of "$1")" 'if .dir == $d then .files // [] else [] end' "$(scope_path "$1" "$(dir_of "$1")").json" 2>/dev/null | grep . || echo '[]'; }

add_files() { merge_run "$1" '.files = ((.files // []) + $new | unique)' --argjson new "$2"; }

start_cook() {
  merge_run "$1" '.cooked = true | .rounds = (.rounds // 0) + 1'
  add_files "$1" "$(scoped_files "$1")"
}

cook_started() { [ "$(run_field "$1" cooked)" = true ] || [ -n "$(pr_of "$1")" ]; }

parked_for() { jq -r '.parked_for // [] | join(", ")' "$H/runs/$1.json" 2>/dev/null; }

built_something() {
  local wt
  wt=$(worktree_of "$1") || return 1
  [ -n "$(uncommitted "$wt")" ] || [ "$(git -C "$wt" rev-list --count HEAD --not --exclude="origin/$1" --remotes=origin 2>/dev/null)" != 0 ]
}

stands_aside() {
  local stage
  stage=$(stage_of "$1")
  case "$stage" in "done"|cancelled|split) return 0 ;; esac
  waits "$1" || [ -n "$(parked_for "$1")" ] \
    || { is_terminal "$stage" && jq -e --arg k "$2" "$BLOCKED_BY"'blocked_by($k)' "$H/runs/$1.json" >/dev/null; }
}

holds_files() {
  local stage
  stage=$(stage_of "$1")
  cook_started "$1" || return 1
  { [ "$stage" != queued ] && ! is_terminal "$stage"; } || [ -n "$(pr_of "$1")" ] || built_something "$1"
}

may_have_to_wait() {
  [ "$(batch_of "$1")" = "$FACTORY" ] && [ "$(run_field "$1" continue)" != true ] && ! cook_started "$1" && [ "$(scoped "$1")" != scope ]
}

holder_in_queue() {
  local key=$1 dir=$2 files=$3 other
  while read -r other; do
    [ "$other" != "$key" ] && [ "$(dir_of "$other")" = "$dir" ] && ! stands_aside "$other" "$key" && holds_files "$other" || continue
    jq -ce --arg by "$other" --argjson files "$files" 'first(.files[]? | select(IN($files[]))) | {by: $by, file: .}' "$H/runs/$other.json" && return
  done < <(cut -f1 "$H/queue")
  return 1
}

archived_holders() {
  local key=$1 dir=$2 files=$3 found other
  touch "$H/closed-prs" "$H/unread-prs"
  jq -cs --arg k "$key" --arg d "$dir" --argjson files "$files" --rawfile closed "$H/closed-prs" --rawfile unread "$H/unread-prs" "$BLOCKED_BY"'
    map(select(.dir == $d and .key != $k)) | group_by(.key)[]
    | select(last | (.stage | IN("done", "cancelled", "split") | not) and (blocked_by($k) | not))
    | map(select('"$PR_OF"' != null)) | last // empty
    | '"$PR_OF"' as $pr | select($pr | IN($closed | split("\n")[]) | not)
    | {by: .key, file: first(.files[]? | select(IN($files[]))), pr: $pr}
    | if $pr | IN($unread | split("\n")[]) then .unread = $pr else . end' "$H/history.jsonl" | while read -r found; do
    other=$(jq -r .by <<<"$found")
    { in_queue "$other" && [ "$(dir_of "$other")" = "$dir" ] && stands_aside "$other" "$key"; } || echo "$found"
  done
}

shares_files() {
  local key=$1 dir files found
  may_have_to_wait "$key" || return 1
  dir=$(dir_of "$key") files=$(scoped_files "$key")
  found=$(holder_in_queue "$key" "$dir" "$files") || found=$(sed -n 1p <<<"$(archived_holders "$key" "$dir" "$files")")
  merge_run "$key" '.shares = $found' --argjson found "${found:-null}"
  [ -n "$found" ]
}

read_archived_prs() {
  local key pr state
  for key in $(cat); do
    ! may_have_to_wait "$key" || archived_holders "$key" "$(dir_of "$key")" "$(scoped_files "$key")" | jq -r .pr
  done | sort -u | while read -r pr; do
    state=$(gh pr view "$pr" --json state --jq .state 2>/dev/null </dev/null)
    lock
    { grep -vxF -- "$pr" "$H/unread-prs" || true; } > "$H/unread-prs.tmp" && mv "$H/unread-prs.tmp" "$H/unread-prs"
    case "$state" in OPEN) ;; MERGED|CLOSED) echo "$pr" >> "$H/closed-prs" ;; *) echo "$pr" >> "$H/unread-prs" ;; esac
    unlock
  done
}

expediter_findings() {
  { cat "$H/expo/$1.json" 2>/dev/null || cat "$H/expo/$1.taken.json" 2>/dev/null; } \
    | jq -r 'if . == [] then empty else "\n## What the expediter found, check that each is settled", (.[] | "- \(.item? // .)\(.why? // "" | if . == "" then "" else ": \(.)" end)") end'
}

start_or_hold() {
  local key=$1 dir=$2 path=$3
  read_archived_prs <<<"$key"
  lock
  if ! claimed_from "$key" "$dir"; then unlock; echo "$key good, not claimed: it was cancelled meanwhile"
  elif shares_files "$key"; then
    back_to_queue "$key"
    unlock
    write_state
    echo "$key good, but it waits for $(jq -r '.shares | "\(.by): both change \(.file)\(if .unread then " (\(.unread) cannot be read)" else "" end)"' "$H/runs/$key.json")"
  else
    merge_run "$key" '.cutoffs = null'
    start_cook "$key"
    unlock
    echo "$key good: $(cook_line < "$path")"
  fi
}

back_to_queue() {
  disarm "$1"
  rm -f "${G:?}/$1.denied"
  echo queued > "$H/stage/$1"
}

park() {
  local key=${1:-} on='' stage
  shift
  if [ "${1:-}" = --on ]; then on=${2:-}; shift 2; [ -n "$on" ] || key=; fi
  [ -n "$key" ] && [[ $on$* == *[![:space:]]* ]] || { echo "usage: run.sh park KEY \"<question for the user>\" | park KEY --on KEY[,KEY...]" >&2; return 2; }
  in_queue "$key" || { echo "$key is not queued"; return 1; }
  stage=$(stage_of "$key")
  case "$stage${on:+ on}" in
    "needs-you on"|"failed on") ! stopped_for_the_user "$key" || { echo "$key stopped at something only the user decides: it waits for their answer"; return 1; } ;;
    *) [ "$stage" != queued ] && ! is_terminal "$stage" || { echo "$key holds no slot: it is $stage"; return 1; } ;;
  esac
  if [ -n "$on" ]; then park_on "$key" "$stage" "$on"; else park_with_question "$key" "$stage" "$*"; fi
}

park_with_question() {
  back_to_queue "$1"
  merge_run "$1" '. + {stage: "needs-you", ended: now, last_stage: $last, continue: null, no_strike: true, blockers: [{blocker: $q, fix: "/sdlc tell \($key) \"<your answer>\""}]}' \
    --arg key "$1" --arg last "$2" --arg q "$3"
  echo needs-you > "$H/stage/$1"
  settle_run "$1"
}

park_on() {
  local key=$1 tickets ticket dir
  dir=$(dir_of "$key")
  tickets=$(jq -nc --arg t "$3" '$t | split(",") | map(gsub("\\s"; "")) | map(select(. != "")) | unique')
  jq -e 'length > 0 and all(.[]; test("^[A-Z][A-Z0-9]*-[0-9]+$"))' <<<"$tickets" >/dev/null || { echo "$3 names no ticket keys" >&2; return 2; }
  write_state
  ! jq -e --arg k "$key" --argjson t "$tickets" "$WAITING"'(.tickets[] | select(.key == $k).dir) as $dir
      | behind([.tickets[] | select(.stage == "queued")]; $dir; $t) | index($k) != null' "$H/state.json" >/dev/null \
    || { echo "$key cannot wait for $3: that waits for $key"; return 1; }
  for ticket in $(jq -r '.[]' <<<"$tickets"); do
    [ -n "$(last_run "$ticket" "$dir")$(ticket_state "$ticket" "$dir")" ] || { echo "$key cannot wait for $ticket: $ticket cannot be read, so nobody would notice when it closes. Ask the user instead"; return 1; }
  done
  back_to_queue "$key"
  unstrike "$key"
  merge_run "$key" '. + {parked_for: $t, continue: (if .cooked then true else null end), last_stage: (if $last | IN("needs-you", "failed") then .last_stage else $last end)}' --argjson t "$tickets" --arg last "$2"
  log_message "$key" factory false "waits for $(parked_for "$key"), and gave its slot back" >/dev/null
  write_state
  echo "$key parked until $(parked_for "$key") is closed"
  ! drained || echo "factory drained: report, then run settle"
}

last_run() {
  if in_queue "$1" && [ "$(dir_of "$1")" = "$2" ]; then jq -c --arg s "$(stage_of "$1")" '. + {stage: $s}' "$H/runs/$1.json" 2>/dev/null || jq -nc --arg s "$(stage_of "$1")" '{stage: $s}'
  else jq -cs --arg k "$1" --arg d "$2" 'map(select(.key == $k and .dir == $d)) | last // empty' "$H/history.jsonl"; fi
}

is_closed() {
  local run pr
  run=$(last_run "$1" "$2")
  [ "$(jq -r .stage <<<"$run")" != "done" ] || return 0
  case "$(ticket_state "$1" "$2")" in "done"|cancelled) return 0 ;; esac
  pr=$(jq -r "$PR_OF // empty" <<<"$run")
  [ -n "$pr" ] && [ "$(gh pr view "$pr" --json state --jq .state 2>/dev/null)" = MERGED ]
}

look_at_parked() {
  local key ticket left
  for key in $(cut -f1 "$H/queue"); do
    [ "$(stage_of "$key")" = queued ] && [ -n "$(parked_for "$key")" ] || continue
    left=$(jq -r '.parked_for[]' "$H/runs/$key.json" | while read -r ticket; do is_closed "$ticket" "$(dir_of "$key")" || echo "$ticket"; done | jq -Rn '[inputs]')
    lock
    [ "$(stage_of "$key")" != queued ] || [ -z "$(parked_for "$key")" ] \
      || merge_run "$key" 'if $left == [] then .parked_for = null | .wake = true else .parked_for = $left end' --argjson left "$left"
    unlock
  done
}

can_go_on() {
  local run key
  while read -r run; do
    key=$(basename "$run" .json)
    in_queue "$key" && owns "$key" "$1" && [ -z "$(limited_until)" ] || continue
    case "$(stage_of "$key") $(run_field "$key" wake) $(run_field "$key" expo_cut)" in
      "queued true"*) lock; merge_run "$key" '.wake = null'; unlock ;;
      "at-the-pass "*true) ;;
      *) continue ;;
    esac
    echo "$key"
    return
  done < <(grep -lE '"(wake|expo_cut)": *true' "$H/runs"/*.json 2>/dev/null)
  return 1
}

owns() {
  if [ -n "$2" ]; then [ "$(batch_of "$1")" = "$FACTORY" ]
  else [ "$(batch_of "$1")" != "$FACTORY" ] && [ "$(run_field "$1" session)" = "${CLAUDE_CODE_SESSION_ID:-}" ]; fi
}

expediters_again() {
  local key
  for key in $(cut -f1 "$H/queue"); do
    [ "$(stage_of "$key") $(run_field "$key" expo_cut)" = "at-the-pass true" ] && owns "$key" "$1" && [ -z "$(limited_until)" ] || continue
    merge_run "$key" '.expo_cut = null'
    printf 'expediter %s: the usage limit cut it off, spawn it again\nticket: %s\ndiff: %s\nwt: %s\n' "$key" "$H/expo/$key.ticket.md" "$H/expo/$key.diff" "$(jq -r '.pass.wt // empty' "$H/runs/$key.json")"
  done
}

parked_unscoped() {
  needs_scoping "$1" && [ "$(run_field "$1" continue)" = true ] && ! cook_started "$1" && [ -z "$(verdict_of "$1")" ] && ! worktree_of "$1" >/dev/null
}

scope_from_answer() {
  jq -n --arg k "$1" --arg d "$(dir_of "$1")" '{verdict: "detail", why: "it was parked before anyone scoped it", questions: [], key: $k, dir: $d, at: now}' > "$(scope_path "$1" "$(dir_of "$1")").json"
}

reset_time() {
  python3 -I - "$1" <<'PY'
import datetime, re, sys
from zoneinfo import ZoneInfo

m = re.search(r"resets\s+(?:(mon|tue|wed|thu|fri|sat|sun)[a-z]*,?\s*)?(?:(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:,?\s+(\d{4}))?,?\s*)?"
              r"(?:at\s+)?(?:(\d{1,2})(?::(\d\d))?\s*([ap])m)?(?:\s*\(([\w+/-]+)\))?", sys.argv[1], re.I)
try:
    weekday, month, day, year, hour, minute, half, zone = m.groups()
    now = datetime.datetime.now(ZoneInfo(zone)) if zone else datetime.datetime.now().astimezone()
    reset = now.replace(hour=int(hour) % 12 + (12 if half in "pP" else 0) if hour else 0, minute=int(minute or 0), second=0, microsecond=0)
    longest = datetime.timedelta(days=8)
    if month:
        reset = reset.replace(month="jan feb mar apr may jun jul aug sep oct nov dec".split().index(month.lower()) + 1, day=int(day), year=int(year or now.year))
        if not year and reset < now - datetime.timedelta(days=180):
            reset = reset.replace(year=now.year + 1)
    elif weekday:
        reset += datetime.timedelta(days=("mon tue wed thu fri sat sun".split().index(weekday.lower()) - now.weekday()) % 7)
        if reset <= now:
            reset += datetime.timedelta(days=7)
    elif hour:
        longest = datetime.timedelta(hours=5)
        if reset <= now:
            reset += datetime.timedelta(days=1)
    if now < reset and reset - now <= longest:
        print(int(reset.timestamp()) + 60)
except Exception:
    pass
PY
}

limited_until() { jq -r 'select(.until > now) | .until' "$H/limit" 2>/dev/null; }

blind_tries() { cat "$H/limit-tries" 2>/dev/null || echo 0; }

usage_limit() {
  local until
  [[ $* == *[![:space:]]* ]] || { echo "usage: run.sh limit \"<the usage limit notice>\"" >&2; return 2; }
  until=$(reset_time "$*")
  if [ -n "$until" ]; then rm -f "$H/limit-tries"
  elif [ -z "$(limited_until)" ]; then
    echo $(($(blind_tries) + 1)) > "$H/limit-tries"
    until=$(($(date +%s) + LIMIT_PAUSE * ($(blind_tries) < CUT_OFFS ? 1 : 4)))
    [ "$(blind_tries)" != "$CUT_OFFS" ] || tell_blind_limit
  fi
  [ -z "$until" ] || jq -n --argjson until "$until" --arg notice "$*" '{until: $until, notice: $notice}' > "$H/limit"
  limit_line
}

tell_blind_limit() {
  local text="The usage limit has stopped the factory's workers $CUT_OFFS times in a row, and its notice names no reset time. Every run keeps its place, and the factory tries again about every hour."
  log_message chef factory true "$text" >/dev/null
  echo "notify the user now, once: $text"
}

limit_clock() { jq -rn --argjson t "$1" '$t | if . - now < 43200 then strflocaltime("%H:%M:%S") else strflocaltime("%Y-%m-%d %H:%M") end'; }

limit_line() {
  local until
  until=$(limited_until)
  [ -z "$until" ] || echo "usage limit: nothing new starts until $(limit_clock "$until"), then the factory goes on by itself"
}

cut_short() {
  local text
  text=$(tr -s '[:space:]' ' ' <<<"$1")
  text=${text# }
  if [[ $text == "$LIMIT_ERROR"* ]]; then text=${text#"$LIMIT_ERROR"}; else [ ${#text} -le 500 ] || return 1; fi
  grep -qiE "^$LIMIT_NOTICE" <<<"$text"
}

cut_off_often() {
  local before
  before=$(jq '.cutoffs // 0' "$H/runs/$1.json" 2>/dev/null || echo 0)
  [ "$before" -ge $((CUT_OFFS - 1)) ] && [ "$(blind_tries)" -le "$before" ]
}

cut_off() {
  local key=$1 when
  cut_short "$2" || return 1
  usage_limit "$2" | grep "^notify the user now"
  if cut_off_often "$key"; then
    merge_run "$key" '.no_strike = true'
    finish "$key" <<<"SDLC-HANDOFF: $(jq -cn --arg k "$key" --arg n "$CUT_OFFS" --arg pr "$(pr_of "$key")" '{pr: $pr, ci: "none", ticket: {moved: true}, blockers: [{blocker: "cut off by the usage limit \($n) times in a row", fix: "/sdlc tell \($k) \"go on\" once there is room"}]}')"
    return
  fi
  when=$(limit_clock "$(jq .until "$H/limit")")
  merge_run "$key" '. + {ended: now, wake: true, cutoffs: ((.cutoffs // 0) + 1), last_stage: $last, continue: (if .cooked then true else null end), blockers: [{blocker: "cut off by the usage limit"}]}' --arg last "$(stage_of "$key")"
  back_to_queue "$key"
  log_message "$key" factory false "cut off by the usage limit: it goes on by itself after $when" >/dev/null
  write_state
  echo "$key cut off by the usage limit: queued to go on after $when"
  ! drained || echo "factory drained: report, then run settle"
}
