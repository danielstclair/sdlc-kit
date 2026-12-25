# shellcheck shell=bash
# Runs that wait without holding a slot, sourced by run.sh: for another ticket's files, for an answer or another ticket
# (`park`), or for the usage limit to reset.
# Files: only a ticket no cook has started on is ever held, and only a run a cook has started on holds one, so two tickets
# never hold each other; a run that itself waits for a ticket holds nothing.
# $H/limit: {until, notice}; nothing is claimed before `until`.
LIMIT_PAUSE="${SDLC_FACTORY_LIMIT_PAUSE:-900}"
LIMIT_NOTICE='(hit|reached) your .{0,40}limit|usage limit (was |is )?reached'

files_of() {
  local dir path
  dir=$(dir_of "$1")
  path="$(scope_path "$1" "$dir").json"
  if jq -e --arg d "$dir" '.dir == $d and (.files // []) != []' "$path" >/dev/null 2>&1; then jq -r '.files[]' "$path"
  elif [ -f "$H/expo/$1.diff" ]; then sed -nE 's#^(\+\+\+ b|--- a)/##p' "$H/expo/$1.diff" | sort -u; fi
}

cook_started() { [ "$(run_field "$1" cooked)" = true ] || [ -n "$(pr_of "$1")" ]; }

parked_for() { jq -r '.parked_for // [] | join(", ")' "$H/runs/$1.json" 2>/dev/null; }

holds_files() {
  local stage
  stage=$(stage_of "$1")
  case "$stage" in "done"|cancelled|split) return 1 ;; esac
  cook_started "$1" && ! waits "$1" && [ -z "$(parked_for "$1")" ] || return 1
  { [ "$stage" != queued ] && ! is_terminal "$stage"; } || [ -n "$(pr_of "$1")" ] || worktree_of "$1" >/dev/null
}

shares_files() {
  local key=$1 dir other files shared found=null
  [ "$(batch_of "$key")" = "$FACTORY" ] && [ "$(run_field "$key" continue)" != true ] && ! cook_started "$key" && [ "$(scoped "$key")" != scope ] || return 1
  dir=$(dir_of "$key") files=$(files_of "$key")
  [ -n "$files" ] || return 1
  while read -r other; do
    [ "$other" != "$key" ] && [ "$(dir_of "$other")" = "$dir" ] && holds_files "$other" || continue
    shared=$(files_of "$other" | grep -xF -- "$files") || continue
    found=$(jq -nc --arg by "$other" --arg file "${shared%%$'\n'*}" '{by: $by, file: $file}')
    break
  done < <(cut -f1 "$H/queue")
  merge_run "$key" '.shares = $found' --argjson found "$found"
  [ "$found" != null ]
}

start_or_hold() {
  local key=$1 dir=$2 path=$3
  lock
  if ! claimed_from "$key" "$dir"; then unlock; echo "$key good, not claimed: it was cancelled meanwhile"
  elif shares_files "$key"; then
    back_to_queue "$key"
    unlock
    write_state
    echo "$key good, but it waits for $(jq -r '.shares | "\(.by): both change \(.file)"' "$H/runs/$key.json")"
  else
    merge_run "$key" '.cooked = true | .rounds = (.rounds // 0) + 1'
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
  [ "$stage" != queued ] && ! is_terminal "$stage" || { echo "$key holds no slot: it is $stage"; return 1; }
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
  local key=$1 tickets
  tickets=$(jq -nc --arg t "$3" '$t | split(",") | map(gsub("\\s"; "")) | map(select(. != "")) | unique')
  jq -e 'length > 0 and all(.[]; test("^[A-Z][A-Z0-9]*-[0-9]+$"))' <<<"$tickets" >/dev/null || { echo "$3 names no ticket keys" >&2; return 2; }
  write_state
  ! jq -e --arg k "$key" --argjson t "$tickets" "$WAITING"'(.tickets[] | select(.key == $k).dir) as $dir
      | behind([.tickets[] | select(.stage == "queued")]; $dir; $t) | index($k) != null' "$H/state.json" >/dev/null \
    || { echo "$key cannot wait for $3: that waits for $key"; return 1; }
  back_to_queue "$key"
  merge_run "$key" '. + {parked_for: $t, continue: (if .cooked then true else null end), last_stage: $last}' --argjson t "$tickets" --arg last "$2"
  log_message "$key" factory false "waits for $(parked_for "$key"), and gave its slot back" >/dev/null
  write_state
  echo "$key parked until $(parked_for "$key") is closed"
  ! drained || echo "factory drained: report, then run settle"
}

is_closed() { case "$(ticket_state "$1" "$2")" in "done"|cancelled) return 0 ;; esac; return 1; }

look_at_parked() {
  local key ticket left
  for key in $(cut -f1 "$H/queue"); do
    [ "$(stage_of "$key")" = queued ] && [ -n "$(parked_for "$key")" ] || continue
    left=$(jq -r '.parked_for[]' "$H/runs/$key.json" | while read -r ticket; do is_closed "$ticket" "$(dir_of "$key")" || echo "$ticket"; done | jq -Rn '[inputs]')
    merge_run "$key" '.parked_for = (if $left == [] then null else $left end)' --argjson left "$left"
  done
}

reset_time() {
  python3 -I - "$1" "$LIMIT_PAUSE" <<'PY'
import datetime, re, sys, time
from zoneinfo import ZoneInfo

notice, pause = sys.argv[1], int(sys.argv[2])
until = time.time() + pause
m = re.search(r"resets (\d{1,2})(?::(\d\d))?\s*([ap])m(?: \(([\w+/-]+)\))?", notice)
if m:
    try:
        now = datetime.datetime.now(ZoneInfo(m[4])) if m[4] else datetime.datetime.now().astimezone()
        reset = now.replace(hour=int(m[1]) % 12 + (12 if m[3] == "p" else 0), minute=int(m[2] or 0), second=0, microsecond=0)
        if reset <= now:
            reset += datetime.timedelta(days=1)
        if reset - now <= datetime.timedelta(hours=5):
            until = reset.timestamp() + 60
    except Exception:
        pass
print(int(until))
PY
}

limited_until() { jq -r 'select(.until > now) | .until' "$H/limit" 2>/dev/null; }

usage_limit() {
  [[ $* == *[![:space:]]* ]] || { echo "usage: run.sh limit \"<the usage limit notice>\"" >&2; return 2; }
  jq -n --argjson until "$(reset_time "$*")" --arg notice "$*" '{until: $until, notice: $notice}' > "$H/limit"
  limit_line
}

limit_line() {
  local until
  until=$(limited_until)
  [ -z "$until" ] || echo "usage limit: nothing new starts until $(clock "$until"), then the factory goes on by itself"
}

cut_off() {
  local key=$1 notice findings when
  notice=$(grep -iEm1 "$LIMIT_NOTICE" <<<"$2") || return 1
  usage_limit "$notice" >/dev/null
  when=$(clock "$(jq .until "$H/limit")")
  findings=$(cat "$H/expo/$key.json" 2>/dev/null || cat "$H/expo/$key.taken.json" 2>/dev/null || echo '[]')
  merge_run "$key" '. + {ended: now, last_stage: $last, continue: (if .cooked then true else null end),
      blockers: ([{blocker: "cut off by the usage limit"}] + [$found[]? | {blocker: "finding of the expediter, check that it is settled: \(.item // .) \(.why // "")"}])}' \
    --arg last "$(stage_of "$key")" --argjson found "$findings"
  back_to_queue "$key"
  log_message "$key" factory false "cut off by the usage limit: it goes on by itself after $when" >/dev/null
  write_state
  echo "$key cut off by the usage limit: queued to go on after $when"
  ! drained || echo "factory drained: report, then run settle"
}
