#!/usr/bin/env bash
# sdlc-factory state + throttle. The calling Claude session is the chef: it runs `claim`, spawns one
# background cook per claimed key, routes each cook's plate through the expediter (`pass`, `expo`),
# and pipes each cook's final report into `finish`.
set -uo pipefail

H="${SDLC_FACTORY_HOME:-$HOME/.claude/sdlc-factory}"
G="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"
PLUGIN_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
. "$PLUGIN_ROOT/skills/sdlc/lib.sh"
STALE="${SDLC_FACTORY_STALE:-7200}"
CLEAR_AFTER="${SDLC_FACTORY_CLEAR_AFTER:-86400}"
TERMINAL=" ready needs-you failed cancelled done split "
AUTO_CLEARED=" ready cancelled done "
FACTORY=factory
RETRIED=retry
CHEF=sdlc-factory
LABEL=factory-ready
STRIKES=3
SCOPE_AGE=259200
mkdir -p "$H/stage" "$H/runs" "$H/logs" "$H/expo" "$H/scope" "$H/chain" "$G"
touch "$H/queue" "$H/history.jsonl"
[ -f "$H/repos.json" ] || echo '{}' > "$H/repos.json"

stage_of() { cat "$H/stage/$1" 2>/dev/null || echo queued; }
is_terminal() { case "$TERMINAL" in *" $1 "*) return 0 ;; esac; return 1; }
alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }
in_queue() { cut -f1 "$H/queue" | grep -qx "$1"; }
dir_of() { awk -F'\t' -v k="$1" '$1 == k { d = $2 } END { print d }' "$H/queue"; }
max() { cat "$H/max" 2>/dev/null || echo 2; }
is_away() { [ -f "$H/away" ]; }
mode() { cat "$H/mode" 2>/dev/null || echo off; }
batch_of() { awk -F'\t' -v k="$1" '$1 == k { b = $3 } END { print b }' "$H/queue"; }
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

# The Claude Code process running the calling session: its workers die with it.
claude_pid() {
  local p=$$ comm
  for _ in 1 2 3 4 5 6 7 8; do
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    [ -n "$p" ] && [ "$p" -gt 1 ] || return
    comm=$(ps -o comm= -p "$p" 2>/dev/null)
    case "${comm##*/}" in claude|"claude "*|agy) echo "$p"; return ;; esac
  done
}

session_running() { [ -n "$1" ] && claude agents --json 2>/dev/null | jq -e --arg s "$1" 'any(.[]; .sessionId == $s)' >/dev/null 2>&1; }

# A claimed run is live while its session's claude process is. Without a known owner, or when a background session
# moved to a new process (its workers carry over), while its stage file changed in the last $STALE seconds.
# ponytail: heartbeat = stage transitions only; a single stage longer than $STALE looks orphaned.
live() {
  local owner
  owner=$(jq -r '.owner // empty' "$H/runs/$1.json" 2>/dev/null)
  if [ -n "$owner" ]; then
    alive "$owner" && return
    session_running "$(jq -r '.session // empty' "$H/runs/$1.json" 2>/dev/null)" || return 1
  fi
  [ $(($(date +%s) - $(mtime "$H/stage/$1"))) -lt "$STALE" ]
}

active() {
  local key stage
  cut -f1 "$H/queue" | while read -r key; do
    [ -n "$key" ] || continue
    stage=$(stage_of "$key")
    [ "$stage" != queued ] && ! is_terminal "$stage" && live "$key" && echo "$key"
  done
}

merge_run() {
  local f="$H/runs/$1.json" filter=$2
  shift 2
  [ -f "$f" ] || echo '{}' > "$f"
  jq "$@" "$filter" "$f" > "$f.$$.tmp" && mv "$f.$$.tmp" "$f"
}

PR_OF='([.handoff.pr, .pass.pr] | map(select(. != null and . != ""))[0])'
pr_of() { jq -r "$PR_OF // empty" "$H/runs/$1.json" 2>/dev/null; }

set_batch() {
  lock
  awk -F'\t' -v OFS='\t' -v k="$1" -v b="$2" '$1 == k { $3 = b } 1' "$H/queue" > "$H/queue.tmp" && mv "$H/queue.tmp" "$H/queue"
  unlock
}

write_state() {
  local key dir batch run url
  while IFS=$'\t' read -r key dir batch; do
    [ -n "$key" ] || continue
    run="$H/runs/$key.json"; [ -f "$run" ] || run=/dev/null
    url=
    [[ $key == GH-* ]] && url=$(git -C "$dir" remote get-url origin 2>/dev/null \
      | sed -nE "s#^.*github\.com[:/]([^/]+/[^/]+)\$#https://github.com/\1#p" | sed -E "s#\.git\$##; s#\$#/issues/${key#GH-}#")
    jq -n --arg key "$key" --arg dir "$dir" --arg batch "$batch" --arg url "$url" --arg stage "$(stage_of "$key")" --slurpfile r "$run" --slurpfile m "$H/messages.jsonl" \
      --argjson releasing "$([ -e "$H/release/$key" ] && echo true || echo false)" \
      --argjson unanswered "$(unanswered "$key" && echo true || echo false)" \
      '{key: $key, dir: $dir, repo: ($dir | split("/") | last), batch: $batch, url: (if $url == "" then null else $url end)}
        + ($r[0] // {}) + {stage: $stage, unanswered: $unanswered, releasing: $releasing, messages: ([$m[] | select(.key == $key and .dir == $dir)] | .[-5:]),
          resume: (if $stage == "needs-you" or $stage == "failed" then "/sdlc tell \($key) \"<your answer>\"" else null end)}'
  done < "$H/queue" | jq -s --slurpfile hist "$H/history.jsonl" --argjson max "$(max)" --argjson clear_after "$CLEAR_AFTER" --argjson away "$(is_away && echo true || echo false)" --arg mode "$(mode)" --arg notice "$(merge_block_line; limit_line)" \
      --argjson runner "$([ -n "$(active)" ] && echo true || echo false)" \
      --slurpfile m "$H/messages.jsonl" --argjson listening "$(listening factory && echo true || echo false)" \
      "$WAITING"'. as $all | map(. + {waiting: waiting($all; $hist)}) | {now: now, listening: $listening, messages: ([$m[] | select(.key == "chef")] | .[-5:]), max: $max, clear_after: $clear_after, away: $away, mode: $mode, notice: $notice, runner: $runner, tickets: ., history: $hist}' > "$H/state.json.$$" \
    && mv "$H/state.json.$$" "$H/state.json"
}

# Serves only www/ (the page and a state.json link), never the logs, tickets or diffs beside it.
dashboard() {
  mkdir -p "$H/www"
  cp "$PLUGIN_ROOT/skills/sdlc/factory/dashboard.html" "$H/www/index.html"
  ln -sf ../state.json "$H/www/state.json"
  alive "$(cat "$H/dashboard.pid" 2>/dev/null)" && return
  local port="${SDLC_FACTORY_PORT:-7433}" pid
  python3 -u -m http.server "$port" --bind 127.0.0.1 --directory "$H/www" > "$H/server.log" 2>&1 &
  pid=$!
  sleep 0.5
  if ! alive "$pid"; then
    python3 -u -m http.server 0 --bind 127.0.0.1 --directory "$H/www" > "$H/server.log" 2>&1 &
    pid=$! port=
    for _ in $(seq 50); do
      port=$(sed -n 's/.* port \([0-9]*\) .*/\1/p' "$H/server.log")
      [ -n "$port" ] && break
      sleep 0.1
    done
  fi
  echo "$pid" > "$H/dashboard.pid"
  echo "http://127.0.0.1:$port/" > "$H/dashboard.url"
  if [ -z "${SDLC_FACTORY_NO_OPEN:-}" ]; then
    if [ "$(uname)" = Darwin ]; then open "http://127.0.0.1:$port/"
    elif command -v xdg-open >/dev/null; then xdg-open "http://127.0.0.1:$port/" >/dev/null 2>&1 &
    fi
  fi
}

# The lock dir holds its owner's PID; a waiter takes it over only once that process is gone.
# shortcut: two waiters seeing the same dead holder can race on the takeover; fine while holders rarely die mid-lock.
lock() {
  local holder since
  while :; do
    if mkdir "$H/lock" 2>/dev/null; then echo $$ > "$H/lock/pid"; return; fi
    holder=$(cat "$H/lock/pid" 2>/dev/null)
    if { [ -n "$holder" ] && ! alive "$holder" && [ "$(cat "$H/lock/pid" 2>/dev/null)" = "$holder" ]; } || { [ -z "$holder" ] && since=$(mtime "$H/lock") && [[ $since =~ ^[1-9][0-9]*$ ]] && [ $(($(date +%s) - since)) -gt 10 ]; }; then
      rm -rf "$H/lock"; continue
    fi
    sleep 0.1
  done
}
unlock() { rm -rf "$H/lock"; }

arm() {
  touch "$G/$1.unattended"
  arm_marker "factory-$1.run" "$(dir_of "$1")" >/dev/null || echo "warning: $1 guard armed by branch only" >&2
  ! is_away || touch "$G/$1.away"
  [ "$(batch_of "$1")" != "$FACTORY" ] || touch "$G/$1.switch"
}

# Removes the markers that arm the guard for KEY.
disarm() { rm -f "$G/$1.unattended" "$G/$1.allow-workflows" "$G/$1.away" "$G/$1.switch" "$G/factory-$1.run"; }

# archive key|batch LIST: moves the tickets whose key (or batch) is in the newline-separated LIST
# from the queue to history.jsonl. Reads state.json, so call write_state first.
archive() {
  local field=$1 members=$2 col tmp dir key
  [ "$field" = key ] && col=1 || col=3
  lock
  tmp=$(mktemp "$H/queue.XXXXXX")
  LIST=$members awk -F'\t' -v c="$col" 'BEGIN { n = split(ENVIRON["LIST"], a, "\n"); for (i = 1; i <= n; i++) d[a[i]] = 1 } !($c in d)' "$H/queue" > "$tmp" \
    && jq -c --arg f "$field" --arg l "$members" '.tickets[] | select(.[$f] as $x | $l | split("\n") | index($x))' "$H/state.json" >> "$H/history.jsonl" \
    && mv "$tmp" "$H/queue"
  unlock
  for dir in "$H/inbox"/*/; do
    key=$(basename "$dir")
    [ "$key" = chef ] || in_queue "$key" || forget_messages "$key"
  done
  for dir in "$H/release"/*; do
    key=$(basename "$dir")
    [ ! -e "$dir" ] || in_queue "$key" || stop_countdown "$key"
  done
}

# Ready and cancelled runs that ended more than $CLEAR_AFTER seconds ago move to history.
# needs-you and failed runs stay queued, so they can still be retried.
auto_clear() {
  local old
  write_state
  old=$(jq -r --arg t "$AUTO_CLEARED" --argjson after "$CLEAR_AFTER" '.now as $now | .tickets[]
    | select((.stage as $s | $t | contains(" \($s) ")) and .ended != null and .enqueued == null and (.releasing | not) and $now - (.closed // .ejected // .ended) > $after) | .key' "$H/state.json")
  [ -z "$old" ] || archive key "$old"
}

# Prints KEY<TAB>dir for each queued key this session may start now, up to MAX live runs machine-wide
# (a factory ticket, also one retried while the factory is off, adds <TAB>`cook sonnet|opus`<TAB>brief path, or `scope`
# when the scoper has not cleared it yet; one that `resume` sent on adds `continue` when this session's own cook still has
# it, else `resume`, each with a model, and<TAB>the path of its notes).
# Runs orphaned by a dead session (crash, reboot, closed terminal) go back to the queue first.
# `claim --factory` is the factory chef's: it takes only tickets intake queued, and nothing unless the factory is on.
# Any other claim leaves those alone. One whose blockers are open stays queued.
claim() {
  local chef=
  if [ "${1:-}" = --factory ]; then
    chef=1; shift
    [ "$(mode)" = on ] || { echo "factory is $(mode): nothing claimed" >&2; return; }
  fi
  if [ -n "${1:-}" ]; then
    local m=$1; [ "$m" -gt 3 ] && m=3; [ "$m" -lt 1 ] && m=1
    echo "$m" > "$H/max"
  fi
  [ -z "$(limited_until)" ] || { limit_line >&2; return; }
  look_at_parked
  [ -z "$chef" ] || { find_blockers; look_at_comments_again; [ "$(mode)" = on ] || return; factory_keys | read_archived_prs; pick_backlog; }
  lock
  local key stage owner running next
  for key in $(cut -f1 "$H/queue"); do
    stage=$(stage_of "$key")
    [ "$stage" = queued ] || is_terminal "$stage" || live "$key" || echo queued > "$H/stage/$key"
  done
  owner="${SDLC_FACTORY_OWNER:-$(claude_pid)}"
  running=$(active | wc -l | tr -d ' ')
  for key in $(blockers_first); do
    [ "$running" -lt "$(max)" ] || break
    [ "$(stage_of "$key")" = queued ] && [ -z "$(parked_for "$key")" ] || continue
    if [ "$(batch_of "$key")" = "$FACTORY" ]; then [ -n "$chef" ] && ! waits "$key" && ! shares_files "$key" || continue; else [ -z "$chef" ] || continue; fi
    next=
    ! needs_scoping "$key" || [ "$(run_field "$key" continue)" != true ] || [ "$(verdict_of "$key")" != split ] || parts_filed "$key" || look_again_instead "$key"
    ! plan_approved "$key" || file_as_planned "$key"
    ! parked_unscoped "$key" || scope_from_answer "$key"
    if split_planned "$key"; then next="split"; merge_run "$key" '.continue = null'
    elif unclear "$key"; then next=$(deep_notes "$key"); merge_run "$key" '.continue = null'
    elif [ "$(run_field "$key" continue)" = true ]; then next=$(go_on "$key")
    elif needs_scoping "$key"; then next=$(scoped "$key"); fi
    merge_run "$key" '(if .continue then {continue, cooked, files, pass, reviews, sent_back} else {} end) + {rounds, consulted, cutoffs} + (if $pr == "" then {} else {files, handoff: {pr: $pr}} end)
      + {started: now, owner: (if $o == "" then null else ($o | tonumber) end), session: (if $s == "" then null else $s end)}' \
      --arg o "$owner" --arg s "${CLAUDE_CODE_SESSION_ID:-}" --arg pr "$(pr_of "$key")"
    case "$next" in ""|cook*|resume*|continue*) start_cook "$key" ;; esac
    disarm "$key"
    rm -f "${G:?}/${key:?}.denied" "${H:?}/expo/${key:?}".{ticket.md,diff}
    [ "$(run_field "$key" continue)" = true ] || rm -f "${H:?}/expo/${key:?}".{patch,json,taken.json}
    arm "$key"
    echo preflight > "$H/stage/$key"
    printf '%s\t%s%s\n' "$key" "$(dir_of "$key")" "${next:+$(printf '\t%s' "$next")}"
    running=$((running + 1))
  done
  unlock
  write_state
}

ci_state() {
  local buckets
  buckets=$(gh pr checks "$1" --json bucket --jq 'map(.bucket) | unique | join(" ")' 2>&1)
  if [ -z "$buckets" ] || grep -q "no checks reported" <<<"$buckets"; then echo none
  elif grep -qvE '^(pass|fail|pending|skipping|cancel)( (pass|fail|pending|skipping|cancel))*$' <<<"$buckets"; then echo unknown
  elif grep -qE 'fail|cancel' <<<"$buckets"; then echo fail
  elif grep -q pending <<<"$buckets"; then echo pending
  else echo pass; fi
}

changed_since_pass() {
  local wt base
  [ -s "$H/expo/$1.patch" ] || return 1
  wt=$(jq -r '.pass.wt // empty' "$H/runs/$1.json") base=$(jq -r '.pass.base // empty' "$H/runs/$1.json")
  [ "$(bash "$PLUGIN_ROOT/skills/sdlc/patch-id.sh" "$wt" "$base" 2>/dev/null)" != "$(cat "$H/expo/$1.patch")" ]
}

# stdin: the worker's final report. Parses its SDLC-HANDOFF line into ready | needs-you (always with a blocker that says
# what to do), or sends a ready run whose diff changed after the pass back to the expediter, once.
finish() {
  local key=$1 log="$H/logs/$1.log" handoff denied pr pr_state='' ci=none stale=false
  [ -s "$log" ] && mv "$log" "$H/logs/$key.$(date +%Y%m%d-%H%M%S).log"
  cat > "$log"
  cp "$G/$key.denied" "$H/logs/$key.denied" 2>/dev/null || rm -f "${H:?}/logs/${key:?}.denied"
  disarm "$key"
  rm -f "${G:?}/${key:?}.denied"
  case "$(stage_of "$key")" in cancelled|"done") write_state; return ;; esac
  handoff=$(sed -n 's/^SDLC-HANDOFF: *//p' "$log" | tail -1)
  printf '%s' "$handoff" | jq -e 'type == "object"' >/dev/null 2>&1 || handoff=null
  [ "$handoff" != null ] || ! cut_off "$key" "$(cat "$log")" || return 0
  merge_run "$key" '.cutoffs = null'
  rm -f "$H/limit-tries"
  denied=$({ cat "$H/logs/$key.denied" 2>/dev/null || true; } | jq -R . | jq -sc .)
  pr=$(jq -r '.pr // empty' <<<"$handoff")
  if [ -n "$pr" ]; then
    pr_state=$(gh pr view "$pr" --json state,isDraft --jq 'if .isDraft then "DRAFT" else .state end' 2>/dev/null)
    ci=$(ci_state "$pr")
  fi
  ! changed_since_pass "$key" || stale=true
  merge_run "$key" '"/sdlc tell \($key) \"<your answer>\"" as $tell
    | . + {ended: now, handoff: $h, last_stage: $last, continue: null}
    | (if $ci == "unknown" or ($ci == "none" and ($h.ci | IN("fail", "pending"))) then $h.ci // "none" else $ci end) as $checks
    | .ticket = ($h.ticket // (if ($h.jira // null) == null then null
        else {moved: ($h.jira | test("review"; "i")), status: $h.jira} end))
    | .blockers = ($h.blockers // [])
        + (if $h == null then [{blocker: "worker ended without an SDLC-HANDOFF line", fix: "\($tell) sends a cook to pick it up, /sdlc retry \($key) starts over"}] else [] end)
        + (if ($h.review.needs_human // 0) == 0 then []
          else [$h.findings[]? | select(.result == "needs-human") | {blocker: .item, fix: $tell}]
            | if . == [] then [{blocker: "\($h.review.needs_human) review item(s) need your decision", fix: "read them on \($pr), then \($tell)"}] else . end end)
        + (if $pr == "" then []
          elif $state != "OPEN" then [{blocker: "PR is \(if $state == "" then "unreadable" else ($state | ascii_downcase) end)", fix: "open or un-draft the PR, then retry"}]
          elif $checks == "fail" then [{blocker: "CI failing on the PR head", fix: "/check-pr \($pr)"}]
          elif $checks == "pending" then [{blocker: "CI still running", fix: "/check-pr \($pr)"}]
          elif $ci == "unknown" and $checks != "pass" then [{blocker: "could not read the CI state of the PR", fix: "check \($pr), then \($tell)"}]
          else [] end)
    | ($pr != "" and .blockers == []) as $finished
    | .warnings = (if $h != null and (.ticket.moved // false) != true
        then ["ticket not moved to review (status: \(.ticket.status // "unknown"))"] else [] end)
      + (if $stale then ["expo-stale: the PR diff changed after the expediter checked it"] else [] end)
      + (if $pr != "" and $checks == "none" then ["no CI ran on this PR: only the local checks of the run back it"] else [] end)
      + (if $finished then [$d[] | "\(.) (denied; the run finished without it)"] else [] end)
    | .blockers = (if $finished then [] else [$d[] | {blocker: ., fix: "decide whether the guard was right, then \($tell)"}] end) + .blockers
    | .blockers += (if .blockers == [] and $pr == "" then [{blocker: "the run ended without a PR", fix: "\($tell), or /sdlc retry \($key)"}] else [] end)
    | .stage = (if .blockers == [] then "ready" else "needs-you" end)' \
    --arg key "$key" --argjson h "$handoff" --argjson d "$denied" --arg last "$(stage_of "$key")" \
    --arg pr "$pr" --arg state "$pr_state" --arg ci "$ci" --argjson stale "$stale"
  case "$pr_state" in
    MERGED) close_run "$key" "done" "PR merged" ;;
    CLOSED) close_run "$key" cancelled "PR closed" ;;
    *)
      if [ "$(run_field "$key" stage)" = ready ] && [ "$stale" = true ] && [ "$(run_field "$key" second_look)" != true ]; then
        ! second_look "$key" || return 0
      fi
      jq -r .stage "$H/runs/$key.json" > "$H/stage/$key" ;;
  esac
  settle_run "$key"
}

second_look() {
  local paths
  paths=$(pass "$1" <<<"AT-THE-PASS: $(jq -c .pass "$H/runs/$1.json")") || return 1
  merge_run "$1" '.second_look = true | .ended = null'
  arm "$1"
  write_state
  printf '%s at-the-pass: the diff changed since the expediter saw it\n%s\n' "$1" "$paths"
}

settle_run() {
  local key=$1 pr consult=
  # needs-you keeps the CI ladder and verdict state: the cook may still continue the run.
  if [ "$(stage_of "$key")" = ready ]; then
    pr=$(pr_of "$key")
    rm -f "${H:?}/expo/${key:?}.taken.json"
    bash "$PLUGIN_ROOT/skills/sdlc/patch-id.sh" clear "$key"
    [[ $pr =~ github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]] && bash "$PLUGIN_ROOT/skills/check-pr/ci.sh" sig-clear "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    log_message "$key" factory false "ready for you: $pr$(jq -r '.warnings // [] | map(" · " + .) | join("")' "$H/runs/$key.json")" >/dev/null
  elif [ "$(stage_of "$key")" = needs-you ]; then
    log_message "$key" factory true "$(jq -r '.blockers | map("\(.blocker) → \(.fix)") | join("\n")' "$H/runs/$key.json")" >/dev/null
    forget_release "$key"
  fi
  if [ "$(stage_of "$key")" = needs-you ] && for_the_consultant "$key"; then
    consult=1
    merge_run "$key" '.consulted = (.consulted // 0) + 1 | .with_consultant = true'
  else strike "$key"; fi
  write_state
  if [ "$(stage_of "$key")" = ready ] && asked_to_release "$key"; then echo "$key ready, release asked for"
  elif [ -n "$consult" ]; then
    echo "$key needs-you: ask the consultant first (run: $H/runs/$key.json)"
  else echo "$key $(stage_of "$key")"; fi
  drained && echo "factory drained: report, then run settle"
  return 0
}

close_run() {
  merge_run "$1" '.last_stage = (.last_stage // $last) | . + {ended: (.ended // now), closed: now, continue: null, enqueued: null, stage: $stage, closed_by: $why, blockers: []}' \
    --arg stage "$2" --arg why "$3" --arg last "$(stage_of "$1")"
  echo "$2" > "$H/stage/$1"
  disarm "$1"
  answered "$1"
  forget_release "$1"
  unstrike "$1"
}

ticket_state() {
  local key=$1 dir=$2
  case "$(bash "$PLUGIN_ROOT/skills/sdlc/tracker.sh" "$dir" "$key")" in
    github) gh issue view "${key#GH-}" --repo "$(origin_repo "$dir")" --json state,stateReason \
      --jq 'if .state != "CLOSED" then "open" elif .stateReason == "NOT_PLANNED" then "cancelled" else "done" end' ;;
    file) bash "$PLUGIN_ROOT/skills/sdlc/ticket-file.sh" "$dir" show "$key" | sed -n '2,/^---$/s/^status: *//p' ;;
    jira) acli jira workitem view "$key" --fields status --json | jq -r 'if .fields.status.statusCategory.key == "done" then "done" else "open" end' ;;
    sous) "$(sous_cli)" show "$key" | jq -r .status ;;
  esac 2>/dev/null
}

reconcile_run() {
  local key=$1 pr state=
  [ "$(stage_of "$key")" != split ] || { reconcile_split "$key"; return; }
  pr=$(pr_of "$key")
  [ -z "$pr" ] || state=$(gh pr view "$pr" --json state --jq .state 2>/dev/null)
  if [ "$state" = OPEN ] && [ -n "$(run_field "$key" enqueued)" ]; then check_queue "$key" "$pr"; return; fi
  case "$state" in
    MERGED) close_run "$key" "done" "PR merged" ;;
    CLOSED) close_run "$key" cancelled "PR closed" ;;
    *)
      case "$(ticket_state "$key" "$(dir_of "$key")")" in
        "done") close_run "$key" "done" "ticket closed" ;;
        cancelled) close_run "$key" cancelled "ticket closed as not planned" ;;
        *) return ;;
      esac ;;
  esac
  echo "$key $(stage_of "$key"): $(run_field "$key" closed_by)"
}

reconcile() {
  local key stage
  for key in $(cut -f1 "$H/queue"); do
    stage=$(stage_of "$key")
    case "$stage" in "done"|cancelled) continue ;; esac
    [ "$stage" = queued ] || is_terminal "$stage" || ! live "$key" || continue
    reconcile_run "$key" &
  done
  wait
}

resume_run() {
  local key=$1 stage
  shift
  in_queue "$key" || { echo "$key is not queued; enqueue it"; return 1; }
  stage=$(stage_of "$key")
  [ "$stage" != "done" ] || { echo "$key is done ($(run_field "$key" closed_by)): a new ticket carries further work"; return 1; }
  [ "$stage" = queued ] || is_terminal "$stage" || ! live "$key" || { echo "$key is running: message its cook"; return 1; }
  not_split "$key" || return 1
  ! split_planned "$key" || ! parts_filed "$key" || { echo "$key is half split: /sdlc retry $key goes on with it, /sdlc cancel $key stops it"; return 1; }
  ! stopped_for_the_user "$key" || { echo "$key stopped at something only the user decides; it goes on once they answer: /sdlc tell $key \"<their answer>\""; return 1; }
  [ $# -eq 0 ] || log_message "$key" chef false "$*" >/dev/null
  if [ "$(mode)" = off ]; then [ "$(batch_of "$key")" != "$FACTORY" ] || set_batch "$key" "$RETRIED"
  elif ! attended "$key"; then set_batch "$key" "$FACTORY"; fi
  merge_run "$key" '.continue = true | .parked_for = null'
  stop_countdown "$key"
  unstrike "$key"
  echo queued > "$H/stage/$key"
  write_state
  echo "$key goes on at the next claim"
}

go_on() {
  local key=$1 notes="$H/resume/$1.md" dir wt how="resume"
  dir=$(dir_of "$key")
  wt=$(worktree_of "$key") || wt="none yet"
  {
    echo "# Go on with $key"
    echo "PR: $(pr_of "$key" | grep . || echo "none yet")"
    echo "Worktree: $wt"
    [ "$(verdict_of "$key")" != good ] || jq -r '.brief // empty | "Brief: \(.)"' "$(scope_path "$key" "$dir").json"
    echo "Last stage: $(run_field "$key" last_stage | grep . || echo unknown)"
    jq -r 'if (.blockers // []) == [] then empty else "\n## What stopped it", (.blockers[] | "- \(.blocker)\(if .fix then " (fix: \(.fix))" else "" end)") end' "$H/runs/$key.json"
    expediter_findings "$key"
    ! is_auto "$key" || not_approved
    printf '\n## Messages, oldest first\n'
    conversation "$key"
  } > "$notes"
  forget_messages "$key"
  [ -z "${CLAUDE_CODE_SESSION_ID:-}" ] || [ "$(run_field "$key" session)" != "$CLAUDE_CODE_SESSION_ID" ] || how="continue"
  printf '%s %s\t%s' "$how" "$(scope_of "$key" "$dir" | jq -r '.model // empty' | grep . || echo opus)" "$notes"
}

# Drains the factory once $STRIKES different tickets in a row needed the user.
strike() {
  [ "$(mode)" = on ] && [ "$(batch_of "$1")" = "$FACTORY" ] || return 0
  case "$(stage_of "$1")" in ready|"done") rm -f "${H:?}/strikes"; return ;; cancelled|split) return ;; esac
  ! only_answers_missing "$1" && [ "$(run_field "$1" no_strike)" != true ] || return 0
  grep -qx "$1" "$H/strikes" 2>/dev/null || echo "$1" >> "$H/strikes"
  [ "$(wc -l < "$H/strikes")" -ge "$STRIKES" ] || return 0
  echo draining > "$H/mode"
  echo "$STRIKES tickets in a row need you ($(paste -sd' ' "$H/strikes")): factory draining"
}

unstrike() {
  [ -f "$H/strikes" ] || return 0
  { grep -vx "$1" "$H/strikes" || true; } > "$H/strikes.$$"
  mv "$H/strikes.$$" "$H/strikes"
}

# stdin: the cook's AT-THE-PASS line. Writes what the expediter reads and prints its prompt paths.
pass() {
  local key=$1 line pr wt base
  line=$(sed -n 's/^AT-THE-PASS: *//p' | tail -1)
  printf '%s' "$line" | jq -e '.pr and .wt and .base' >/dev/null 2>&1 || { echo "no AT-THE-PASS line with pr, wt and base"; return 1; }
  pr=$(jq -r .pr <<<"$line") wt=$(jq -r .wt <<<"$line") base=$(jq -r .base <<<"$line")
  git -C "$wt" diff "origin/$base...HEAD" > "$H/expo/$key.diff" || { echo "cannot diff $wt against origin/$base"; return 1; }
  bash "$PLUGIN_ROOT/skills/sdlc/patch-id.sh" "$wt" "$base" > "$H/expo/$key.patch"
  case "$key:$(bash "$PLUGIN_ROOT/skills/sdlc/tracker.sh" "$wt" "$key")" in
    GH-*) bash "$PLUGIN_ROOT/skills/fetch-ticket/gh-issue.sh" "$key" "$wt" ;;
    *:file) bash "$PLUGIN_ROOT/skills/sdlc/ticket-file.sh" "$wt" show "$key" ;;
    *:jira) acli jira workitem view "$key" --fields summary,description --json | jq -r -f "$PLUGIN_ROOT/skills/fetch-ticket/adf.jq" ;;
    *:sous) "$(sous_cli)" show "$key" | jq -r '"# \(.id): \(.title)\n\n\(.notes // "")"' ;;
  esac > "$H/expo/$key.ticket.md" 2>/dev/null
  [ -s "$H/expo/$key.ticket.md" ] || echo "Ticket $key unavailable: check the diff for defects only." > "$H/expo/$key.ticket.md"
  merge_run "$key" '. + {pass: {pr: $pr, wt: $wt, base: $base, at: now}}' --arg pr "$pr" --arg wt "$wt" --arg base "$base"
  add_files "$key" "$(git -C "$wt" diff --name-only --no-renames -z "origin/$base...HEAD" | jq -Rsc 'split("\u0000") | map(select(. != ""))')"
  echo at-the-pass > "$H/stage/$key"
  write_state
  printf 'ticket: %s\ndiff: %s\nwt: %s\n' "$H/expo/$key.ticket.md" "$H/expo/$key.diff" "$wt"
}

# stdin: the expediter's final report. Stores its findings for the cook's pr-feedback to take.
expo() {
  local key=$1 line report
  report=$(cat)
  line=$(sed -n 's/^EXPO: *//p' <<<"$report" | tail -1)
  if [ -z "$line" ] && cut_short "$report"; then
    usage_limit "$report"
    if ! cut_off_often "$key"; then
      merge_run "$key" '.expo_cut = true | .cutoffs = (.cutoffs // 0) + 1'
      echo "$key keeps its slot at the pass: run.sh wait wakes you after that, and inbox says to spawn its expediter again"
      return
    fi
  else rm -f "$H/limit-tries"; fi
  merge_run "$key" '.expo_cut = null | .cutoffs = null'
  printf '%s' "$line" | jq -e '.findings | type == "array"' >/dev/null 2>&1 || line='{"findings":[],"error":"expediter ended without an EXPO line"}'
  jq -c .findings <<<"$line" > "$H/expo/$key.json"
  merge_run "$key" '. + {expo: {findings: ($e.findings | length), sensitive: ($e.sensitive | if type == "array" then map(tostring) else null end), error: $e.error, at: now}}' --argjson e "$line"
  if [ "$(run_field "$key" second_look)" = true ] && [ "$(jq '.findings | length' <<<"$line")" = 0 ]; then
    merge_run "$key" '.ended = now | if .expo.error then . else .warnings |= map(select(startswith("expo-stale") | not)) end'
    disarm "$key"
    echo ready > "$H/stage/$key"
    settle_run "$key"
    return
  fi
  echo fixing-review > "$H/stage/$key"
  write_state
  echo "$key expo: $(jq length "$H/expo/$key.json") findings$(jq -r '.error // empty | " (\(.))"' <<<"$line")"
}

# Prints the expediter's pending findings once (then marks them taken), else [].
expo_take() {
  local f="$H/expo/$1.json"
  [ -f "$f" ] || { echo '[]'; return; }
  cat "$f"
  mv "$f" "$H/expo/$1.taken.json"
}

fix_bar() {
  if [ "$1" = chain ]; then
    shift
    (cd "$H/chain" && touch -- "$@")
  elif [ -f "$H/chain/$1" ]; then
    echo chain
  fi
}

repo() {
  local want=$1 dir root g
  dir=$(jq -r --arg r "$want" '.[$r] // empty' "$H/repos.json")
  [ -n "$dir" ] && [ -d "$dir" ] && { echo "$dir"; return; }
  local IFS=:
  for root in ${SDLC_REPO_ROOTS:-}; do
    while read -r g; do
      dir=$(dirname "$g")
      if git -C "$dir" remote get-url origin 2>/dev/null | grep -qiE "[:/]$want(\.git)?$"; then
        jq --arg r "$want" --arg d "$dir" '.[$r] = $d' "$H/repos.json" > "$H/repos.json.tmp" && mv "$H/repos.json.tmp" "$H/repos.json"
        echo "$dir"; return
      fi
    done < <(find "$root" -maxdepth 4 \( -name node_modules -o -name worktrees \) -prune -o -type d -name .git -print 2>/dev/null)
  done
  return 1
}

enqueue() { enqueue_as "$(date +%Y%m%d-%H%M%S)" "$@"; }

enqueue_as() {
  local batch=$1 arg key dir main
  shift
  lock
  for arg in "$@"; do
    key=${arg%%@*} dir=${arg#*@}
    [ -d "$dir" ] || { echo "skip $key: no repo dir in $arg"; continue; }
    main=$(main_checkout "$dir")
    [ "$dir" -ef "$main" ] || dir=$main
    in_queue "$key" && { echo "skip $key: already queued (use retry)"; continue; }
    mark_auto "$key" "$dir"
    printf '%s\t%s\t%s\n' "$key" "$dir" "$batch" >> "$H/queue"
    [ "$batch" != "$FACTORY" ] || is_auto "$key" || approve_asked "$key"
    rm -f "$H/runs/$key.json" "$H/expo/$key".* "$H/chain/$key"
    forget_messages "$key"
    forget_release "$key"
    echo queued > "$H/stage/$key"
    echo "queued $key → $dir"
  done
  unlock
  write_state
}

status() {
  reconcile
  write_state
  merge_block_line
  limit_line
  factory_status
  echo "live runs: $(active | wc -l | tr -d ' ') (max $(max))$(is_away && echo ' · away mode')"
  alive "$(cat "$H/dashboard.pid" 2>/dev/null)" && echo "dashboard: $(cat "$H/dashboard.url")"
  jq -r '.now as $now | ["KEY", "REPO", "STAGE", "ELAPSED", "PR", "CI", "NEXT"],
    (.tickets[] | [.key, .repo, .stage,
      (if .started then "\((((.ended // $now) - .started) / 60) | floor)m" else "-" end),
      (.handoff.pr // "-"), (.handoff.ci // "-"),
      (if .stage == "needs-you" or .stage == "failed" then "\(.blockers[0].blocker // "see its report in logs/\(.key).log") → \(.resume)"
        elif .stage == "ready" and .enqueued then "in the merge queue" elif .stage == "ready" then "review the PR, or /sdlc tell \(.key) \"release it\"" elif .stage == "split" then "runs as \(.parts | join(", "))" else .waiting // .closed_by // "-" end)])
    | @tsv' "$H/state.json" | if command -v column >/dev/null; then column -t -s $'\t'; else cat; fi
  jq -r '.now as $now | [.messages[], .tickets[].messages[]] | sort_by(.at) | .[-6:] | if . == [] then empty else "messages:",
    (.[] | "  \((($now - .at) / 60) | floor)m ago  \(.key)  \(.from)\(if .question then " asks" else "" end): \(.text | gsub("\n"; " · ") | .[0:200])") end' "$H/state.json"
  local dir waiting=
  for dir in "$H/inbox"/*/; do ! unanswered "$(basename "$dir")" || waiting+=" $(basename "$dir")"; done
  [ -z "$waiting" ] || echo "unanswered:$waiting"
  print_questions
}

retry() {
  local key=$1
  in_queue "$key" || { echo "$key is not queued; enqueue it"; exit 1; }
  local stage; stage=$(stage_of "$key")
  [ "$stage" != queued ] && ! is_terminal "$stage" && live "$key" && { echo "$key is running; cancel it first"; exit 1; }
  not_split "$key" || exit 1
  rm -f "$H/runs/$key.json" "$H/expo/$key".*
  forget_release "$key"
  if [ "$(batch_of "$key")" = "$FACTORY" ] && [ "$(mode)" = off ]; then
    set_batch "$key" "$RETRIED"
  fi
  settle_scope_for_retry "$key"
  echo queued > "$H/stage/$key"
  write_state
  echo "requeued $key"
}

cancel() {
  local key=$1
  in_queue "$key" || { echo "$key is not queued"; exit 1; }
  local before
  lock
  before=$(stage_of "$key")
  merge_run "$key" '. + {ended: now, stage: "cancelled", last_stage: $last, closed_by: null}' --arg last "$before"
  echo cancelled > "$H/stage/$key"
  unlock
  [ "$before" != split ] || drop_parts "$key"
  disarm "$key"
  forget_messages "$key"
  forget_release "$key"
  write_state
  case "$before" in split|"done") ;; *) ! parts_filed "$key" || tell_filed "$key" ;; esac
  echo "cancelled $key (stop its scope-$key, scope-$key-deep, cook-$key and expo-$key workers)"
}

away_rules() {
  if [ "$(guard_profile)" = relaxed ]; then echo "runs go on past repo ask rules (guards strict denies them instead)"
  else echo "repo ask rules now deny; runs that hit one end needs-you"; fi
}

# Away mode: no run waits on a human. The guard profile decides whether a repo `ask` rule is allowed or denied.
away() {
  local key
  case "${1:-}" in
    on)
      touch "$H/away"
      for key in $(active); do touch "$G/$key.away"; done
      echo "away mode on: $(away_rules)" ;;
    off)
      [ "$(mode)" = off ] || { echo "away mode stays on while the factory is $(mode)"; return; }
      rm -f "$H/away"
      for key in $(cut -f1 "$H/queue"); do rm -f "$G/$key.away"; done
      echo "away mode off" ;;
    *) is_away && echo "away mode on" || echo "away mode off" ;;
  esac
  write_state
}

# --- the switch: on | off [now] | settle, and what the chef runs each tick: intake, claim --factory, merge ---

chef_row() {
  [ -s "$H/chef" ] && claude agents --json --all 2>/dev/null | jq -ce --arg id "$(cat "$H/chef")" 'first(.[] | select(.id == $id))' 2>/dev/null
}
chef_running() { chef_row | jq -e '.pid' >/dev/null 2>&1; }

start_chef() {
  local out id dir others=()
  while read -r dir; do others+=(--add-dir "$dir"); done < <(sed 1d "$H/watch")
  out=$(cd "$(head -1 "$H/watch")" && claude --bg --name "$CHEF" --model fable --effort low "/loop 15m /sdlc-kit:sdlc tick" ${others[@]+"${others[@]}"} 2>&1) \
    && id=$(sed -nE 's/.*backgrounded[^0-9a-f]+([0-9a-f]{6,}).*/\1/p' <<<"$out" | head -1) && [ -n "$id" ] \
    || { echo "could not start the factory session: $out" >&2; return 1; }
  echo "$id" > "$H/chef"
  rm -f "$H/merge-blocked"
  echo "factory session started: claude attach $id"
}

# Deletes the session (its transcript stays): a stopped one hands its running workers to the next process.
stop_chef() {
  local id
  id=$(cat "$H/chef" 2>/dev/null)
  [ -n "$id" ] || return 0
  if chef_row >/dev/null; then
    claude stop "$id" >/dev/null 2>&1
    claude rm "$id" >/dev/null 2>&1
    chef_row >/dev/null && { echo "could not remove the factory session: run claude rm $id" >&2; return 1; }
  fi
  rm -f "$H/chef"
}

stop_dashboard() {
  local pid
  pid=$(cat "$H/dashboard.pid" 2>/dev/null)
  [ -n "$pid" ] && ps -o command= -p "$pid" 2>/dev/null | grep -qF "http.server" && kill "$pid"
  rm -f "$H/dashboard.pid" "$H/dashboard.url"
}

factory_keys() { awk -F'\t' -v b="$FACTORY" '$3 == b { print $1 }' "$H/queue"; }
factory_live() { active | grep -xF -f <(factory_keys); }
drained() { [ "$(mode)" = draining ] && [ -z "$(factory_live)" ]; }

on() {
  local dirs=() arg dir slots=
  typed_by_user "the factory" || return 1
  for arg in "$@"; do
    case "$arg" in MAX=*) slots=${arg#MAX=} ;; *) dirs+=("$arg") ;; esac
  done
  [[ $slots =~ ^[1-3]?$ ]] || { echo "MAX must be 1, 2 or 3" >&2; return 2; }
  [ ${#dirs[@]} -gt 0 ] || dirs=("$PWD")
  for dir in "${dirs[@]}"; do
    git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || { echo "$dir is not a git repo" >&2; return 1; }
    [[ $dir != *[[:space:]]* ]] || { echo "$dir: paths with spaces are not supported" >&2; return 1; }
  done
  for dir in "${dirs[@]}"; do
    dir=$(main_checkout "$dir")
    grep -qxF "$dir" "$H/watch" 2>/dev/null || echo "$dir" >> "$H/watch"
  done
  if [ -n "$slots" ]; then echo "$slots" > "$H/max"; elif [ "$(mode)" = off ]; then echo 2 > "$H/max"; fi
  rm -f "$H/strikes" "$H/limit" "$H/limit-tries"
  chef_running || { stop_chef && start_chef; } || return 1
  [ "$(mode)" != off ] || date +%s > "$H/since"
  echo on > "$H/mode"
  away on >/dev/null
  write_state
  factory_status
}

off() {
  local key
  [ "$(mode)" != off ] || { echo "factory is off"; summary; return; }
  echo draining > "$H/mode"
  if [ "${1:-}" = now ]; then
    stop_chef || return 1
    for key in $(announced_releases); do stop_countdown "$key"; done
    for key in $(factory_keys); do
      is_terminal "$(stage_of "$key")" || { disarm "$key"; echo queued > "$H/stage/$key"; }
    done
  fi
  write_state
  if drained; then settle; else echo "factory draining: finishing $(factory_live | paste -sd' ' -), then off (off now stops them)"; fi
  summary
}

# Everything a drained factory leaves behind: markers, away mode, dashboard, and last the session this may run in.
settle() {
  local key
  drained || { echo "factory is $(mode)$(factory_live | sed 's/^/, still running /' | paste -sd' ' -)"; return 1; }
  [ -z "$(announced_releases)" ] || { echo "still releasing $(announced_releases | paste -sd' ' -): keep run.sh wait listening, then settle"; return 1; }
  for key in $(factory_keys); do
    is_terminal "$(stage_of "$key")" || echo queued > "$H/stage/$key"
    disarm "$key"
  done
  rm -f "$H/mode" "$H/strikes" "$H/merge-blocked"
  away off >/dev/null
  stop_dashboard
  write_state
  echo "factory off"
  stop_chef
}

unwatch() {
  local dir
  dir=$(main_checkout "${1:-$PWD}")
  grep -qxF "$dir" "$H/watch" 2>/dev/null || { echo "not watching $dir"; return 1; }
  grep -vxF "$dir" "$H/watch" > "$H/watch.tmp"
  mv "$H/watch.tmp" "$H/watch"
  ! triages "$dir" || triage off "$dir"
  echo "stopped watching $dir"
}

factory_status() {
  [ "$(mode)" != off ] || { echo "factory: off"; return; }
  local dir
  echo "factory: $(mode) · session $(chef_running && echo running || echo "not running (/sdlc on restarts it)") · merge $([ -f "$H/automerge" ] && echo on || echo off) · decide $(decides && echo on || echo off)"
  while read -r dir; do echo "  watching $dir ($(bash "$PLUGIN_ROOT/skills/sdlc/tracker.sh" "$dir"))$(! triages "$dir" || echo " · auto-triage")"; done < "$H/watch"
}

scope_path() {
  case "$1" in
    GH-*) echo "$H/scope/$1.$(cksum <<<"$2" | cut -d' ' -f1)" ;;
    *) echo "$H/scope/$1" ;;
  esac
}

scope_of() {
  jq -c --arg d "$2" --argjson age "$SCOPE_AGE" 'select(.dir == $d and now - .at < $age)' "$(scope_path "$1" "$2").json" 2>/dev/null
}

cook_line() { jq -r '"cook \(.model)" + (if .brief then "\t\(.brief)" else "" end)'; }

scoped() {
  local good
  good=$(scope_of "$1" "$(dir_of "$1")" | jq -c 'select(.verdict == "good")')
  if [ -n "$good" ] && { ! is_auto "$1" || [ -z "$(only_the_user "$(scope_path "$1" "$(dir_of "$1")").json")" ]; }; then cook_line <<<"$good"; else echo scope; fi
}

settle_scope_for_retry() {
  local dir path
  dir=$(dir_of "$1")
  path=$(scope_path "$1" "$dir")
  [ "$(verdict_of "$1")" != split ] || return 0
  if jq -e --arg d "$dir" '.dir == $d and (.verdict | IN("good", "stale"))' "$path.json" >/dev/null 2>&1; then
    jq '.model = (if .verdict == "good" then .model else "opus" end) | .verdict = "good" | .at = now' "$path.json" > "$path.json.tmp" \
      && mv "$path.json.tmp" "$path.json"
  else
    rm -f "$path.json" "$path.md"
  fi
}

read_verdict() {
  local line
  line=$(sed -n 's/^SCOPE: *//p' | tail -1)
  jq -ce 'select((.verdict | IN("good", "stale", "detail", "split")) and (.why | type == "string"))
    | .questions = [.questions // [] | if type == "array" then .[] else . end | if type == "object" then [.[] | tostring] | join(" ") else tostring end]
    | .files = [.files // [] | arrays[] | strings | ltrimstr("./") | select(. != "")]
    | if .sensitive | type == "array" then .sensitive |= map(tostring) else . end' 2>/dev/null <<<"$line" \
    || echo '{"verdict":"detail","why":"the scoper gave no verdict","questions":[]}'
}

needs_scoping() { case "$(batch_of "$1")" in "$FACTORY"|"$RETRIED") return 0 ;; *) return 1 ;; esac; }

claimed_from() { in_queue "$1" && needs_scoping "$1" && [ "$(stage_of "$1")" = preflight ] && [ "$(dir_of "$1")" = "$2" ]; }

scope() {
  local key=${1%%@*} dir=${1#*@} path report verdict why ticket='' deep=false
  path=$(scope_path "$key" "$dir")
  report=$(cat)
  if ! grep -q '^SCOPE:' <<<"$report" && cut_short "$report"; then
    if claimed_from "$key" "$dir"; then cut_off "$key" "$report"; else echo "$key not scoped: $(usage_limit "$report")"; fi
    return
  fi
  rm -f "$H/limit-tries"
  verdict=$(read_verdict <<<"$report")
  ! claimed_from "$key" "$dir" || ! unclear "$key" || deep=true
  [ "$(jq -r .verdict <<<"$verdict")" != split ] || verdict=$(plan_split "$key" "$dir" $deep "$verdict" <<<"$report")
  sed -n '/^# Brief/,/^SCOPE:/p' <<<"$report" | sed '/^SCOPE:/d' > "$path.md"
  if [ ! -s "$path.md" ]; then
    rm "$path.md"
    verdict=$(jq -c 'if .verdict == "good" then .verdict = "detail" | .why = "the scoper wrote no brief" else . end' <<<"$verdict")
  fi
  if [ $deep = true ] && [ "$(jq -r .verdict <<<"$verdict")" = good ]; then
    ticket=$(sed -n '/^# Ticket/,/^# Brief/p' <<<"$report" | sed '1d;$d')
    [ -n "$ticket" ] || [[ $key != GH-* ]] || verdict=$(jq -c '.verdict = "detail" | .why = "the scoper wrote no ticket" | .questions = []' <<<"$verdict")
  fi
  jq --arg k "$key" --arg d "$dir" --arg brief "$path.md" '. + {key: $k, dir: $d, at: now,
      model: (if .model == "sonnet" and .size == "S" then "sonnet" else "opus" end),
      brief: (if .verdict == "good" then $brief else null end)}' <<<"$verdict" > "$path.json.tmp" && mv "$path.json.tmp" "$path.json"
  if is_auto "$key" && claimed_from "$key" "$dir"; then
    if ! triages "$dir" && ! has_work "$key"; then drop_auto "$key"; write_state; echo "$key not taken: auto-triage is off"; return; fi
  fi
  if [ $deep = false ] && claimed_from "$key" "$dir" && unclear "$key"; then echo "$key $(deep_notes "$key")"; return; fi
  if is_auto "$key" && claimed_from "$key" "$dir"; then
    why=$(only_the_user "$path.json")
    if [ -z "$why" ]; then
      own_issue "$key" "$dir"
      case $? in
        1) why=$NOT_ALONE ;;
        2) if has_work "$key"; then disarm "$key"; echo queued > "$H/stage/$key"; else drop_auto "$key"; fi; rm -f "$path".{json,md}; write_state; echo "$key not taken: GitHub did not answer, it is looked at again later"; return ;;
      esac
    fi
    [ -z "$why" ] || { has_work "$key" && only_answers_missing "$key"; } || { ask_user "$key" "$dir" "$why"; return; }
  fi
  ! is_auto "$key" || [ ! -f "$path.md" ] || not_approved >> "$path.md"
  if claimed_from "$key" "$dir" && split_planned "$key"; then echo "$key split"
  elif [ "$(jq -r .verdict "$path.json")" != good ]; then
    echo "$key $(jq -r '"\(.verdict): \(.why)"' "$path.json")"
    ! claimed_from "$key" "$dir" || end_uncooked "$key" "$path.json"
  elif claimed_from "$key" "$dir"; then
    rm -f "$G/$key.denied"
    [ -z "$ticket" ] || ! settle_ticket "$key" "$dir" "$ticket" || return 0
    start_or_hold "$key" "$dir" "$path.json"
  else
    jq -r '"\(.key) good, not claimed: \(.model)\t\(.brief)"' "$path.json"
  fi
}

end_uncooked() {
  finish "$1" <<<"SDLC-HANDOFF: $(jq -c '{key, pr: "", ci: "none", ticket: {moved: true, status: "not started"}, blockers: [{blocker: "\(.verdict): \(.why)",
    fix: (if .verdict == "stale" then "close the ticket, or /sdlc retry \(.key) to run it anyway"
      else "\(.questions | join(" ") | if . == "" then "add the missing detail" else . end) Answer with /sdlc tell \(.key) \"<your answer>\", or in the ticket and then /sdlc retry \(.key); /sdlc \(.key) runs it yourself without scoping" end)}]}' "$2")"
}

backlog() {
  local dirs=("$@") dir key verdict
  if [ ${#dirs[@]} -eq 0 ]; then while read -r dir; do dirs+=("$dir"); done < <(cat "$H/watch" 2>/dev/null); fi
  [ ${#dirs[@]} -gt 0 ] || dirs=("$PWD")
  for dir in "${dirs[@]}"; do
    dir=$(main_checkout "$dir")
    for key in $(open_tickets "$dir" unlabelled); do
      seen "$key" "$dir" && continue
      verdict=$(scope_of "$key" "$dir")
      printf '%s\t%s\t%s\n' "$key" "$dir" "${verdict:--}"
    done
  done
}

label() {
  local arg key dir out rc=0
  for arg in "$@"; do
    key=${arg%%@*} dir=${arg#*@}
    [ -d "$dir" ] || { echo "$key: no repo dir in $arg" >&2; rc=1; continue; }
    if out=$(label_ticket "$key" "$dir" 2>&1); then echo "labelled $key"; else echo "$key: $out" >&2; rc=1; fi
  done
  return $rc
}

label_ticket() {
  local key=$1 dir=$2
  case "$(bash "$PLUGIN_ROOT/skills/sdlc/tracker.sh" "$dir" "$key")" in
    file) bash "$PLUGIN_ROOT/skills/sdlc/ticket-file.sh" "$dir" label "$key" "$LABEL" ;;
    github)
      gh label create "$LABEL" --repo "$(origin_repo "$dir")" --description "OK for the factory to run" >/dev/null 2>&1
      gh issue edit "${key#GH-}" --repo "$(origin_repo "$dir")" --add-label "$LABEL" ;;
    sous) "$(sous_cli)" edit "$key" --add-label "$LABEL" ;;
    jira) label_jira_ticket "$key" ;;
    *) echo "add the $LABEL label with the tracker's MCP"; return 1 ;;
  esac
}

jira_labels() {
  local ticket
  ticket=$(acli jira workitem view "$1" --fields labels --json 2>&1)
  jq -er '.fields | objects | .labels // [] | join(",")' 2>/dev/null <<<"$ticket" || { echo "$ticket"; return 1; }
}

label_jira_ticket() {
  local labels
  labels=$(jira_labels "$1") || { echo "cannot read its labels: $labels"; return 1; }
  [[ ,$labels, != *,$LABEL,* ]] || return 0
  acli jira workitem edit --key "$1" --yes --labels "${labels:+$labels,}$LABEL" || return 1
  labels=$(jira_labels "$1") && [[ ,$labels, == *,$LABEL,* ]] || { echo "the $LABEL label did not stick"; return 1; }
}

sous_cli() { command -v sous || ls "$HOME/Applications/Sous.app/Contents/Helpers/sous" /Applications/Sous.app/Contents/Helpers/sous 2>/dev/null | head -1; }

# Prints the keys of DIR's open tickets that are `labelled` or `unlabelled` for the factory, most urgent first, then oldest.
open_tickets() {
  local dir=$1 which=$2 tracker project out search
  tracker=$(bash "$PLUGIN_ROOT/skills/sdlc/tracker.sh" "$dir")
  case "$tracker" in
    file) bash "$PLUGIN_ROOT/skills/sdlc/ticket-file.sh" "$dir" "$which" "$LABEL" ;;
    github)
      if [ -n "$(bash "$PLUGIN_ROOT/skills/sdlc/config.sh" "$dir" .github.project)" ]; then
        bash "$PLUGIN_ROOT/skills/sdlc/board.sh" "$dir" ready "$LABEL" "$which"
        return
      fi
      if [ "$which" = unlabelled ]; then search=(--search "-label:\"$LABEL\""); else search=(--label "$LABEL"); fi
      out=$(cd "$dir" && gh issue list "${search[@]}" --state open --limit 100 --json number,createdAt --jq 'sort_by(.createdAt)[] | "GH-\(.number)"' 2>&1) \
        && echo "$out" || { echo "skip $dir: $out" >&2; return 1; } ;;
    jira)
      out=$(acli jira workitem search --jql "$([ "$which" = unlabelled ] && echo "(labels is EMPTY OR labels != \"$LABEL\")" || echo "labels = \"$LABEL\"") AND statusCategory = \"To Do\" AND assignee = currentUser() ORDER BY priority DESC, created ASC" --fields key,summary,description --json --paginate 2>&1) \
        && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$out" || { echo "skip $dir: $out" >&2; return 1; }
      jq -r --arg repo "$(origin_repo "$dir")" '.[] | . as $t
        | [.fields.description | .. | objects | select(.type == "paragraph" or .type == "listItem") | [.. | .text? // empty] | join("")]
        | if any(.[]; test("^\\s*Repo:\\s*(https://github[.]com/)?\($repo | gsub("[.]"; "[.]"))/?(\\s|$)"; "i")) then $t.key else empty end' <<<"$out" ;;
    sous)
      project=$(sous_project "$dir")
      [ -n "$project" ] || { echo "skip $dir: no sous.project in the sdlc config" >&2; return 1; }
      if [ "$which" = unlabelled ]; then search=(); else search=(--label "$LABEL"); fi
      out=$("$(sous_cli)" tasks "$project" ${search[@]+"${search[@]}"} 2>&1) || { echo "skip $dir: $out" >&2; return 1; }
      jq -r '{"urgent": 0, "high": 1, "medium": 2, "low": 3} as $rank
        | map(select((.status == "todo" or .status == "backlog") and ($which == "labelled" or (.labels // [] | index($label) | not)))) | sort_by($rank[.priority] // 4, (.id | capture("(?<n>[0-9]+)$").n | tonumber))[] | .id' --arg label "$LABEL" --arg which "$which" <<<"$out" ;;
    linear) echo "linear $dir: list it with the Linear MCP" >&2; return 1 ;;
  esac
}

# A ticket runs once: GitHub numbers repeat across repos, every other key is unique.
ran_before() { jq -e --arg k "$1" --arg d "$2" 'select(.key == $k and (($k | startswith("GH-") | not) or .dir == $d))' "$H/history.jsonl" 2>/dev/null | grep -q .; }

seen() { in_queue "$1" || ran_before "$1" "$2"; }

# Queues labelled tickets the factory has not run yet, from every watched repo, or the KEY@DIR ones given.
intake() {
  [ "$(mode)" = off ] || reconcile
  [ "$(mode)" = on ] || { echo "factory is $(mode)"; return; }
  local found=("$@") fresh=() dir key arg
  if [ ${#found[@]} -eq 0 ]; then
    while read -r dir; do
      for key in $(open_tickets "$dir" labelled); do found+=("$key@$dir"); done
    done < "$H/watch"
  fi
  for arg in "${found[@]+"${found[@]}"}"; do
    [ "$(dir_of "${arg%%@*}")" != "${arg#*@}" ] || mark_auto "${arg%%@*}" "${arg#*@}"
    seen "${arg%%@*}" "${arg#*@}" || fresh+=("$arg")
  done
  queue_all_parts
  if [ ${#fresh[@]} -gt 0 ]; then enqueue_as "$FACTORY" "${fresh[@]}"; else echo "no new tickets"; fi
}

automerge() {
  case "${1:-}" in
    on) typed_by_user merge || return 1; touch "$H/automerge"; forget_release chef ;;
    off) rm -f "$H/automerge" ;;
    "") ;;
    *) echo "usage: run.sh automerge [on|off]" >&2; return 2 ;;
  esac
  [ -f "$H/automerge" ] && echo "factory merges ready PRs" || echo "factory leaves ready PRs to you"
}

# Goes on with releases already announced, then merges the factory's ready PRs when the setting is on, except those the
# user's last word holds. Prints why each other one waits.
merge() {
  continue_releases
  [ -f "$H/automerge" ] || { automerge; return; }
  local key pr why head code turn=
  ! rechecking || turn=taken
  for key in $(factory_keys); do
    [ "$(stage_of "$key")" = ready ] || continue
    pr=$(jq -r 'select(.enqueued == null and .ejected == null) | .handoff.pr // empty' "$H/runs/$key.json")
    [ -n "$pr" ] || continue
    if why=$(held "$key"); then echo "waiting $key $pr: $why"
    elif [ -e "$H/release/$key" ]; then continue
    elif asked_to_release "$key"; then echo "waiting $key $pr: the user asked for this release: run release $key"
    elif why=$(needs_the_users_word "$key"); then echo "waiting $key $pr: nobody approved this ticket by hand and $why: the user releases it"
    elif unanswered "$key" || unanswered chef || [ -n "$(unsorted_message "$key" "$(lapsed_at "$key")")" ]; then echo "waiting $key $pr: a message is not answered yet"
    else
      head=$(mergeable_head "$key" "$pr"); code=$?
      case "$code$turn" in
        0*) merge_head "$key" "$pr" "$head" ;;
        2) ! ask_recheck "$key" "$pr" "$head" || turn=taken ;;
        3*) ask_review "$key" "$pr" "$head" ;;
        *) echo "waiting $key $pr: $head" ;;
      esac
    fi
  done
  write_state
}

# Prints the head to merge, or why not. Exit 2: `recheck` settles it; 3: a review does.
mergeable_head() {
  local key=$1 pr=$2 repo n view head blocked code
  [[ $pr =~ github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]] || { echo "not a GitHub PR"; return 1; }
  repo=${BASH_REMATCH[1]} n=${BASH_REMATCH[2]}
  view=$(gh pr view "$pr" --json headRefOid,state,isDraft,mergeable,reviewDecision,baseRefName --jq .) && [ -n "$view" ] || { echo "PR unreadable"; return 1; }
  blocked=$(jq -r 'if .state != "OPEN" then "PR is \(.state)" elif .isDraft then "PR is a draft" elif .mergeable != "MERGEABLE" then "GitHub says \(.mergeable)"
    elif (.reviewDecision // "" | IN("", "APPROVED") | not) then "review: \(.reviewDecision)" else empty end' <<<"$view")
  [ "$blocked" != "GitHub says CONFLICTING" ] || { echo "$blocked"; return 2; }
  [ -z "$blocked" ] || { echo "$blocked"; return 1; }
  head=$(jq -r .headRefOid <<<"$view")
  blocked=$(gh pr checks "$pr" --json bucket --jq 'map(.bucket) | unique | join(" ")' 2>&1)
  case "$blocked" in
    pass|"pass skipping") ;;
    ""|skipping|*"no checks reported"*)
      ! awaits_github "$head" || { echo "GitHub's checks have not started on ${head:0:7}"; return 1; }
      blocked=$(local_checks "$repo" "$head" "$(jq -r .baseRefName <<<"$view")") || { code=$?; echo "$blocked"; return $code; } ;;
    *) echo "checks: $blocked"; return 1 ;;
  esac
  if ! blocked=$(bash "$PLUGIN_ROOT/skills/sdlc/asks.sh" check merge "$repo#$n" --sha "$head" --factory "$key"); then
    if only_the_exception "$key" "$blocked"; then
      blocked=$(covers "$key" merge "$repo#$n" "$head"); code=$?
      [ $code = 0 ] || { echo "$blocked"; return $code; }
      blocked="the factory's own checks changed meanwhile"
    fi
    echo "$blocked"
    return 1
  fi
  ! grep -qE "^  allowed for factory run $key: " <<<"$blocked" || { echo "$head"; return; }
  blocked=$(jq -cn --arg c "merge.sh $repo $n --head $head" --arg d "$H" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$PLUGIN_ROOT/skills/sdlc/merge-gate.sh")
  if [ -n "$blocked" ]; then
    blocked=$(jq -r .hookSpecificOutput.permissionDecisionReason <<<"$blocked")
    grep -qE 'has no review of its current head|review left [0-9]+ high-severity' <<<"$blocked" || { echo "$blocked"; return 1; }
    head -1 <<<"$blocked"
    return 3
  fi
  echo "$head"
}

merge_pr() {
  [[ $1 =~ github\.com/([^/]+/[^/]+)/pull/([0-9]+) ]] || return 1
  bash "$PLUGIN_ROOT/skills/release/merge.sh" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" --head "$2"
}

clear_done() {
  write_state
  local finished
  finished=$(jq -r --arg t "${TERMINAL% split } " '.tickets | group_by(.batch)[]
    | select(all(.stage as $s | $t | contains(" \($s) "))) | .[0].batch' "$H/state.json")
  [ -n "$finished" ] || { echo "nothing to clear"; return; }
  archive batch "$finished"
  write_state
  echo "archived batches: $(echo "$finished" | tr '\n' ' ')"
}

. "$PLUGIN_ROOT/skills/sdlc/factory/messages.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/releases.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/recheck.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/exception.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/order.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/triage.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/scoping.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/split.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/switches.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/waiting.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/summary.sh"

cmd=${1:-status}
shift || true
case "$cmd" in repo|preflight|expo-take|wait|covers) ;; *) auto_clear ;; esac
case "$cmd" in
  enqueue) enqueue "$@" ;;
  repo) repo "$@" ;;
  preflight) exec bash "$PLUGIN_ROOT/skills/sdlc/preflight.sh" "$1" "${2:-}" ;;
  claim) claim "$@" ;;
  finish) finish "$@" ;;
  pass) pass "$@" ;;
  expo) expo "$@" ;;
  expo-take) expo_take "$@" ;;
  fix-bar) fix_bar "$@" ;;
  dashboard) write_state; dashboard; cat "$H/dashboard.url" ;;
  status) status ;;
  retry) retry "$@" ;;
  cancel) cancel "$@" ;;
  clear) clear_done ;;
  away) away "$@" ;;
  on) on "$@" ;;
  off) off "$@" ;;
  settle) settle ;;
  unwatch) unwatch "$@" ;;
  intake) intake "$@" ;;
  automerge) automerge "$@" ;;
  triage) triage "$@" ;;
  decide) decide "$@" ;;
  escalate) escalate "$@" ;;
  merge-blocked) merge_blocked "$@" ;;
  park) park "$@" ;;
  limit) usage_limit "$@" ;;
  summary) summary ;;
  merge) merge_works merge; merge ;;
  recheck) recheck "$@" ;;
  covers) covers "$@" ;;
  release) [ "${2:-}" = --now ] || merge_works release; release_run "$@" ;;
  intent) merge_works intent; intent "$@" ;;
  send) send "$@" ;;
  inbox) inbox "$@" ;;
  wait) wait_for_message "$@" ;;
  say) say "$@" ;;
  messages) messages "$@" ;;
  resume) resume_run "$@" ;;
  backlog) backlog "$@" ;;
  scope) scope "$@" ;;
  split) split_ticket "$@" ;;
  label) label "$@" ;;
  *) echo "usage: run.sh enqueue KEY@DIR... | repo org/name | preflight DIR [KEY] | claim [--factory] [MAX] | pass KEY <cook-report | expo KEY <expo-report | expo-take KEY | fix-bar [chain] KEY... | finish KEY <report | dashboard | status | retry KEY | cancel KEY | clear | away [on|off] | on [MAX=n] [DIR...] | off [now] | settle | unwatch [DIR] | intake [KEY@DIR...] | automerge [on|off] | triage on|off [DIR] | decide [on|off] | escalate KEY | merge-blocked merge|intent|release WHY | park KEY QUESTION | park KEY --on KEY[,KEY...] | limit NOTICE | summary | split KEY@DIR | merge | recheck KEY | covers KEY ACTION TARGET | release KEY [--now] | intent KEY|chef release|hold|cancel|answer|unclear QUOTE | send KEY|chef TEXT | inbox [--factory] | wait [--factory] | say [--question] KEY|chef TEXT | messages [KEY] | resume KEY [TEXT] | backlog [DIR...] | scope KEY@DIR <scoper-report | label KEY@DIR..." >&2; exit 2 ;;
esac
