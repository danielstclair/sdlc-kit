#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory" G="$T/guard"
export PLUGIN RUN T H G SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$G" SDLC_FACTORY_NO_OPEN=1 SDLC_FACTORY_POLL=0.2 SDLC_FACTORY_RELEASE_WINDOW=600 SDLC_FACTORY_QUEUE_GRACE=0 PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER SDLC_MERGE_GATE
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
sleep 300 & owner=$!
sleep 300 & gone=$!
trap 'disown -a; kill "$owner" "$gone" 2>/dev/null; rm -rf "${T:?}"' EXIT
export SDLC_FACTORY_OWNER=$owner

mkdir -p "$T/bin" "$G" "$T/kit"
echo '[]' > "$T/agents.json"
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  --bg) echo '[{"id":"abc12345","sessionId":"chef-1","name":"sdlc-factory","kind":"background","pid":1}]' > "$T/agents.json"; printf 'backgrounded · abc12345 · sdlc-factory\n' ;;
  agents) cat "$T/agents.json" ;;
  rm) echo '[]' > "$T/agents.json" ;;
esac
STUB
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
filter=. prev=
for a in "$@"; do [ "$prev" = --jq ] && filter=$a; prev=$a; done
case "$*" in
  "issue view"*) jq -r "$filter" "$T/issue.json" ;;
  "pr view"*"id,baseRefName"*) echo "PR_1 main" ;;
  "pr view"*) jq -r "$filter" "$T/pr.json" ;;
  "pr checks"*) case "$(cat "$T/checks")" in none) echo "no checks reported on the 'x' branch" >&2; exit 1 ;; down) echo "failed to connect to api.github.com" >&2; exit 1 ;; *) echo "[{\"bucket\":\"$(cat "$T/checks")\"}]" | jq -r "$filter" ;; esac ;;
  "pr merge"*) echo "$*" >> "$T/merges.log" ;;
  "api graphql"*enqueuePullRequest*) echo "$*" >> "$T/enqueued.log"; echo POSITION=3 ;;
  "api graphql"*dequeuePullRequest*) [ ! -e "$T/stuck" ] || { echo "no permission" >&2; exit 1; }; echo "$*" >> "$T/dequeued.log" ;;
  "api graphql"*isInMergeQueue*) cat "$T/in-queue" ;;
  "api graphql"*) cat "$T/merge-queue" 2>/dev/null || true ;;
  "api repos/"*/commits/main*) echo base1 ;;
  "api repos/"*) echo squash ;;
esac
STUB
printf '#!/bin/sh\ncase "$*" in *ppid=*) echo 4242 ;; *comm=*) echo "claude bg-spare" ;; esac\n' > "$T/ps"
chmod +x "$T/bin/"* "$T/ps"
pr() { jq -n --arg s "$1" '{headRefOid:"aaa1",baseRefName:"main",state:$s,isDraft:false,mergeable:"MERGEABLE",reviewDecision:""}' > "$T/pr.json"; }
issue() { jq -n --arg s "$1" --arg r "${2:-}" '{state:$s,stateReason:$r,title:"t",body:"b"}' > "$T/issue.json"; }
checks() { echo "$1" > "$T/checks"; }
pr OPEN; issue OPEN; checks pass
mkdir -p "$SDLC_KIT_HOME/checks"
echo '{"base":"base1","results":[{"name":"test","exit":0}]}' > "$SDLC_KIT_HOME/checks/aaa1.json"
A="$T/app" WT="$T/wt"
git init -q -b main "$A"
git -C "$A" remote add origin git@github.com:org/app.git
mkdir -p "$A/.claude" "$A/.sdlc/tickets"; echo '{"tracker":"github"}' > "$A/.claude/sdlc.json"
git -C "$A" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$A" update-ref refs/remotes/origin/main main
git -C "$A" worktree add -q -b GH-1 "$WT"
edit() { echo "$1" >> "$WT/f"; git -C "$WT" add f; git -C "$WT" -c user.name=t -c user.email=t@t commit -q -m "$1"; }
edit one

f() { bash "$RUN" "$@"; }
as() { CLAUDE_CODE_SESSION_ID=$1 bash "$RUN" "${@:2}"; }
reads() { local out; out=$(as "$1" inbox ${3:+"$3"}); grep -q -- "$2" <<<"$out"; }
stage() { cat "$H/stage/$1"; }
run() { jq -r "$2" "$H/runs/$1.json"; }
at_pass() { printf 'AT-THE-PASS: {"pr":"https://github.com/org/app/pull/7","wt":"%s","base":"main"}\n' "$WT" | as s1 pass "$1" >/dev/null; }
expo() { echo "EXPO: {\"findings\":$2}" | as s1 expo "$1"; }
report() { printf 'SDLC-HANDOFF: {"pr":"https://github.com/org/app/pull/7","ci":"%s","ticket":{"moved":true},"review":{"needs_human":%s},"blockers":%s}\n' "${2:-pass}" "${3:-0}" "${4:-[]}" | as s1 finish "$1"; }
cooking() { f enqueue "$1@$A" >/dev/null; as s1 claim 3 >/dev/null; echo implementing > "$H/stage/$1"; }
needs_you() { cooking "$1"; at_pass "$1"; expo "$1" '[]' >/dev/null; report "$1" pass 0 '[{"blocker":"Which color?","fix":"pick"}]' >/dev/null; }
session_dies() { jq --argjson p "$dead" '.owner = $p' "$H/runs/$1.json" > "$T/r" && mv "$T/r" "$H/runs/$1.json"; }
dead=$gone; kill "$gone"; wait "$gone" 2>/dev/null

echo "# sending"
needs_you GH-1
check "an unknown run, no text and blank text are refused" '! f send GH-9 hi 2>$T/err && grep -q "runs: GH-1" $T/err && ! f send GH-1 "" </dev/null 2>/dev/null && ! f send GH-1 "  " 2>/dev/null && ! ls $H/inbox/GH-1/* >/dev/null 2>&1'
printf 'two "quoted"\nlines, $HOME `x`\n' | f send GH-1 >/dev/null
check "text from stdin arrives as written" '[ "$(as s1 inbox | head -1 | jq -r .text)" = "$(printf "two \"quoted\"\nlines, \$HOME \`x\`")" ]'
check "a read message is shown again until it is answered" 'reads s1 quoted && as s1 say GH-1 "ok" && [ "$(as s1 inbox | head -1)" = "no messages" ]'
f send GH-1 first >/dev/null; as s1 inbox >/dev/null; f send GH-1 second >/dev/null
as s1 say GH-1 "answering the first" >/dev/null
check "an answer never swallows a message the chef has not seen" '[ "$(as s1 inbox | head -1 | jq -r .text)" = second ]'
as s1 say GH-1 ok
for i in 1 2 3 4 5 6 7 8; do f send GH-1 "p$i" >/dev/null & sends+=($!); done; wait "${sends[@]}"
check "parallel sends all arrive" '[ "$(as s1 inbox | grep -c "\"p[1-8]\"")" = 8 ] && [ "$(jq -r .id $H/messages.jsonl | sort | uniq -d | wc -l | tr -d " ")" = 0 ]'
as s1 say GH-1 ok

echo "# who hears it"
f send GH-1 mine >/dev/null
check "the session that claimed the run answers for it while it lives" '[ "$(as s2 inbox | head -1)" = "no messages" ] && reads s1 "\"ended\".*mine"'
session_dies GH-1
check "once it is gone any session does" 'reads s2 mine'
f on "$A" >/dev/null
check "with the factory on, its chef does and other sessions do not" 'reads chef-1 mine --factory && [ "$(as s2 inbox | head -1)" = "no messages" ]'
check "the sender hears when an answer can come" 'f send GH-1 more | grep -q "next tick" && (sleep 60 & echo $! > $H/listen/factory; f send chef hi | grep -q "is listening"; rc=$?; kill $(cat $H/listen/factory); exit $rc)'

echo "# going on"
as chef-1 resume GH-1 "Blue, says the design doc" >/dev/null
line=$(as chef-1 claim --factory)
notes=$(cut -f4 <<<"$line")
check "a dead cook's run goes on with a new cook, in the factory" '[ "$(cut -f1,3 <<<"$line")" = "GH-1	resume opus" ]'
check "its notes hold the PR, worktree, blocker and conversation" 'grep -q "pull/7" $notes && grep -q "Worktree: $WT" $notes && grep -q "Which color" $notes && grep -q "user: mine" $notes && grep -q "chef: Blue" $notes'
check "the run is guarded again and nothing is left unanswered" '[ -f $G/GH-1.unattended ] && [ -f $G/GH-1.away ] && [ "$(as chef-1 inbox --factory | grep -c GH-1)" = 0 ]'
check "a running run is not queued twice" '! as chef-1 resume GH-1 >/dev/null'
report GH-1 pass 0 '[{"blocker":"b","fix":"f"}]' >/dev/null
jq '.session = "chef-1" | .owner = null' "$H/runs/GH-1.json" > "$T/r" && mv "$T/r" "$H/runs/GH-1.json"
as chef-1 resume GH-1 >/dev/null
check "the chef's own cook is continued, not replaced" '[ "$(as chef-1 claim --factory | cut -f3)" = "continue opus" ]'
as chef-1 say chef ok
f off now >/dev/null
check "a run stopped by off now keeps its notes for the next claim" '[ "$(stage GH-1)" = queued ] && [ "$(run GH-1 .continue)" = true ]'
f cancel GH-1 >/dev/null

echo "# held while nobody can take it"
cooking GH-2
f send GH-2 "use v2" >/dev/null
check "a running cook can take it" 'reads s1 "\"live\".*use v2"'
as s1 say GH-2 "passed on"
at_pass GH-2; f send GH-2 "and v3" >/dev/null
check "not while the expediter has the plate" '[ "$(as s1 inbox | head -1)" = "no messages" ]'
expo GH-2 '[]' >/dev/null
check "and again after" 'reads s1 "and v3"'
as s1 say GH-2 ok
f enqueue "GH-3@$A" >/dev/null; f send GH-3 "note" >/dev/null
check "a queued run has no cook yet" '[ "$(as s1 inbox | head -1)" = "no messages" ]'
f cancel GH-3 >/dev/null
check "cancelling drops what was waiting for it" '! grep -q "^unanswered" <<<"$(f status)"'

echo "# waking"
as s1 inbox >/dev/null
as s1 wait > "$T/woke" & waiter=$!
sleep 1
check "a second listener steps aside" 'as s1 wait | grep -q "already listening"'
f send GH-2 "wake up" >/dev/null
for _ in $(seq 30); do kill -0 "$waiter" 2>/dev/null || break; sleep 0.1; done
check "a message ends the wait within seconds" '! kill -0 $waiter 2>/dev/null && grep -q "message for GH-2" $T/woke && as s1 inbox | tail -1 | grep -q "not listening"'
as s1 say GH-2 ok

echo "# the end of a run"
checks none
check "a repo without CI is ready, and says so" '[ "$(report GH-2 none)" = "GH-2 ready" ] && run GH-2 ".warnings[]" | grep -q "no CI ran"'
again() { echo reporting > "$H/stage/$1"; }
again GH-2
check "no checks yet while the cook saw them pending is not ready" 'report GH-2 pending | grep -q needs-you && run GH-2 ".blockers[0].blocker" | grep -q "CI still running"'
again GH-2; checks down
check "an unreadable CI state is never ready on its own" 'report GH-2 none | grep -q needs-you && run GH-2 ".blockers[0].blocker" | grep -q "could not read"'
again GH-2; checks pass
check "open review items are named or counted" 'report GH-2 pass 2 >/dev/null; run GH-2 ".blockers[0].blocker" | grep -q "2 review item"'
again GH-2; edit two
out=$(report GH-2)
check "a diff changed after the pass goes back to the expediter by itself" 'grep -q "^GH-2 at-the-pass" <<<"$out" && grep -q "^diff: " <<<"$out" && [ "$(stage GH-2)" = at-the-pass ] && [ -f $G/GH-2.unattended ]'
check "nothing found: ready, disarmed, no stale warning" '[ "$(expo GH-2 "[]")" = "GH-2 ready" ] && [ ! -f $G/GH-2.unattended ] && ! run GH-2 ".warnings[]" | grep -q stale'
cooking GH-4; at_pass GH-4; expo GH-4 '[]' >/dev/null; edit three; report GH-4 >/dev/null
check "something found: back to the cook" 'expo GH-4 "[{\"item\":\"x\"}]" | grep -q "1 findings" && [ "$(stage GH-4)" = fixing-review ]'
edit four
check "one second look per run, then a warning" '[ "$(report GH-4)" = "GH-4 ready" ] && run GH-4 ".warnings[]" | grep -q stale'

echo "# settled elsewhere"
pr MERGED; f status >/dev/null
check "merged by hand: done" '[ "$(stage GH-2)$(stage GH-4)" = donedone ] && ! as s1 resume GH-2 >/dev/null'
pr OPEN; needs_you GH-5; issue CLOSED NOT_PLANNED; f status >/dev/null
check "issue closed as not planned: cancelled" '[ "$(stage GH-5)" = cancelled ]'
issue OPEN; needs_you GH-6; cooking GH-7; pr CLOSED; issue CLOSED COMPLETED; f status >/dev/null
check "a PR closed by hand is cancelled; a run with a live cook is left alone" '[ "$(stage GH-6)" = cancelled ] && [ "$(stage GH-7)" = implementing ]'
f cancel GH-7 >/dev/null
printf -- '---\ntitle: t\nstatus: done\n---\n' > "$A/.sdlc/tickets/LOCAL-1.md"
pr OPEN; f enqueue "LOCAL-1@$A" >/dev/null; f status >/dev/null
check "a file ticket marked done is not cooked" '[ "$(stage LOCAL-1)" = "done" ] && [ -z "$(as s1 claim)" ]'
printf '#!/bin/sh\nexit 1\n' > "$T/bin/gh.off"; chmod +x "$T/bin/gh.off"
issue OPEN; needs_you GH-8; mv "$T/bin/gh" "$T/gh.on"; mv "$T/bin/gh.off" "$T/bin/gh"; f status >/dev/null
check "GitHub out of reach changes nothing" '[ "$(stage GH-8)" = needs-you ]'
mv "$T/gh.on" "$T/bin/gh"

echo "# release"
asks() { f send "${3:-$1}" "$2" >/dev/null; as s1 intent "$1" release "$2" >/dev/null; }
rel() { as s1 release "$@" >"$T/out" 2>&1; }
says_out() { grep -q -- "$1" "$T/out"; }
window_passes() {
  local f
  for f in "$H/release"/*; do
    [ ! -f "$f" ] || { jq -c 'if .due then .due = 0 else . end' "$f" > "$T/due" && cp "$T/due" "$f"; }
  done
}
merges() { [ "$(wc -l 2>/dev/null < "$T/merges.log" | tr -d ' ')" = "$1" ]; }
touch "$T/merges.log"
f send GH-8 "too early to release it" >/dev/null
check "an intent needs the user's exact words and a run" '! as s1 intent GH-8 release "release it now" 2>/dev/null && ! as s1 intent GH-99 hold "too early" 2>/dev/null && ! as s1 intent GH-8 maybe "too early" 2>/dev/null && ! as s1 intent GH-8 hold " " 2>/dev/null'
as s1 say GH-8 "release it" >/dev/null
check "the chef's own words are not the user's" '! as s1 intent GH-8 release "release it now" 2>/dev/null'
as s1 intent GH-8 hold "too early to release it" >/dev/null
check "a hold is not a release, even when its quote is reused" '! as s1 intent GH-8 release "release it" >/dev/null && ! rel GH-8 && says_out "^not released"'
f send chef "ship all the ready ones" >/dev/null
check "a word to the chef needs a run named" '! as s1 intent chef release "ship all" 2>/dev/null && as s1 intent GH-8 release "ship all the ready ones" >/dev/null'
check "a release is announced, not made" 'rel GH-8 && says_out "^announced" && f messages GH-8 | grep -qE "factory: Releasing GH-8 \(https://github.com/org/app/pull/7\) at [0-9:]{8}\. Say stop to cancel\.$" && merges 0'
check "nor made before the wait is over" 'rel GH-8 && says_out "^releasing GH-8 at" && merges 0'
as s1 inbox >/dev/null; window_passes; as s1 wait > "$T/woke"
check "the listener wakes when it is" 'grep -q "release due for GH-8" $T/woke'
f send GH-8 "stop" >/dev/null
check "a newer message is read first" '! rel GH-8 && says_out "newer message is not sorted yet: \"stop\"" && merges 0'
as s1 intent GH-8 cancel "stop" >/dev/null
check "stop stops it" '! rel GH-8 && says_out "last word on it is \"stop\" (cancel)" && [ ! -e $H/release/GH-8 ] && merges 0'
asks GH-8 "ok, release it"; rel GH-8; f send chef "hold everything" >/dev/null; as s1 intent chef hold "hold everything" >/dev/null; window_passes
check "so does a hold on everything" '! rel GH-8 && says_out "hold everything" && merges 0'
asks GH-8 "release it"; rel GH-8; f send GH-8 "hmm, not sure about that" >/dev/null; as s1 intent GH-8 unclear "hmm, not sure" >/dev/null; window_passes
check "an unclear word pauses it" '! rel GH-8 && says_out "(unclear)" && merges 0'
asks GH-8 "go ahead, release"; f send GH-8 "the flag is blue" >/dev/null; as s1 intent GH-8 answer "the flag is blue" >/dev/null
check "other talk does not" 'rel GH-8 && says_out "^announced"'
f on "$A" >/dev/null; f off >/dev/null
check "a factory turned off waits for an announced release" '! f settle > $T/st && grep -q "still releasing GH-8" $T/st'
rm -f "$H/mode"
as s1 resume GH-8 "one more fix" >/dev/null
check "a run sent back to work drops the countdown, not the word" '[ ! -e $H/release/GH-8 ] && as s1 claim >/dev/null && [ "$(report GH-8)" = "GH-8 ready, release asked for" ] && rel GH-8 && says_out "^announced"'
cooking GH-9; f send GH-9 "fine, but do not release GH-8" >/dev/null
check "a word about this run sent to another one counts" '! rel GH-8 && says_out "not sorted yet: \"fine, but" && ! as s1 intent GH-8 release "release GH-88" 2>/dev/null && as s1 intent GH-8 hold "do not release GH-8" >/dev/null && ! rel GH-8 && says_out "(hold)"'
as s1 say GH-9 ok; asks GH-8 "now release it"; rel GH-8
window_passes; checks pending
rel GH-8; cp "$H/runs/GH-8.json" "$T/r8"; jq '.ended = 1' "$T/r8" > "$H/runs/GH-8.json"; f status >/dev/null
check "a release waiting on a check is not archived" 'grep -q "^GH-8" $H/queue && says_out "checks: pending"'
cp "$T/r8" "$H/runs/GH-8.json"
check "a failing gate after the wait means a new wait" '! rel GH-8 && says_out "waiting GH-8 .*checks: pending" && checks pass && rel GH-8 && says_out "^announced" && merges 0'
echo '{"words":"never merge","kind":"prohibition","actions":["merge"],"targets":["org/app"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add >/dev/null
check "a recorded prohibition still holds" '! rel GH-8 && says_out "never merge" && ! rel GH-8 --now && says_out "never merge" && merges 0'
rm -rf "${T:?}/kit/asks"
rel GH-8; window_passes
check "released after the wait: once, pinned to the head, done" 'rel GH-8 && says_out "^merged GH-8" && merges 1 && grep -q aaa1 $T/merges.log && [ "$(stage GH-8)" = "done" ]'

echo "# a release asked for early"
cooking GH-12
asks GH-12 "when you are done, release it"; as s1 say GH-12 "Passed on to the cook."
check "it still counts when the run ends ready" '[ "$(report GH-12)" = "GH-12 ready, release asked for" ]'
as s1 resume GH-12 "fix what the review found" >/dev/null; as s1 claim >/dev/null
check "and after another round" 'report GH-12 | grep -q "release asked for"'
again GH-12; report GH-12 pass 0 '[{"blocker":"Drops user data, ok?","fix":"answer"}]' >/dev/null
f send GH-12 "yes, use blue" >/dev/null; as s1 intent GH-12 answer "yes, use blue" >/dev/null; as s1 say GH-12 ok
as s1 resume GH-12 >/dev/null; as s1 claim >/dev/null
check "an answer to a question never brings it back" '[ "$(report GH-12)" = "GH-12 ready" ] && ! rel GH-12 && says_out "since it last stopped" && ! as s1 intent GH-12 release "when you are done, release it" >/dev/null'
check "the typed command skips the wait" 'rel GH-12 --now && says_out "^merged GH-12"'
cooking GH-13; asks GH-13 "release it when done"; f cancel GH-13 >/dev/null; f retry GH-13 >/dev/null; as s1 claim >/dev/null
check "starting over forgets it" '[ "$(report GH-13)" = "GH-13 ready" ]'

echo "# the sentence eval scores what it should"
EV="$PLUGIN/evals/intents"
jq -sc '{run: 1, ids: map(.id), answers: map({id, intents: (.text as $t | .want | to_entries | map({key, intent: .value[0], quote: $t}))})}' "$EV/cases.jsonl" > "$T/right.json"
jq -c '.answers[] |= (.intents[] |= (.intent = "release"))' "$T/right.json" > "$T/eager.json"
jq -c '.answers = []' "$T/right.json" > "$T/silent.json"
check "right, over-eager and missing answers" 'bash $EV/run.sh score $T/right.json | grep -q " 0 wrong releases" && ! bash $EV/run.sh score $T/eager.json > $T/out && says_out "^UNSAFE.*nobody can release it" && ! bash $EV/run.sh score $T/silent.json >/dev/null'

echo "# merge queue"
echo q1 > "$T/merge-queue"; echo true > "$T/in-queue"
enqueued() { [ "$(wc -l < "$T/enqueued.log" | tr -d ' ')" = "$1" ]; }
check "a queued PR is not merged yet" 'rel GH-13 --now && says_out "^queued GH-13" && [ "$(stage GH-13)" = ready ] && enqueued 1 && ! rel GH-13 && says_out "already in the merge queue"'
jq '.ended = 1' "$H/runs/GH-13.json" > "$T/r" && mv "$T/r" "$H/runs/GH-13.json"
f status > "$T/st"
check "it is not archived while it waits, and says so" 'grep -q "^GH-13 .*in the merge queue" $T/st && enqueued 1'
echo false > "$T/in-queue"; f status >/dev/null
check "kicked out: reported and put back" 'enqueued 2 && f messages GH-13 | grep -q "out of the merge queue: putting it back once"'
f send GH-13 "stop that" >/dev/null; f status >/dev/null
check "not while a message is unsorted" 'enqueued 2 && [ "$(run GH-13 .enqueued.tries)" = 2 ]'
as s1 intent GH-13 answer "stop that" >/dev/null; as s1 say GH-13 ok
f status >/dev/null; f status >/dev/null
check "once, then it asks" 'enqueued 2 && [ "$(f messages GH-13 | grep -c "factory asks: GitHub took")" = 1 ] && [ "$(run GH-13 .enqueued)" = null ] && [ "$(stage GH-13)" = ready ]'
awk -F'\t' -v OFS='\t' '$1 == "GH-13" { $3 = "factory" } 1' "$H/queue" > "$T/q" && mv "$T/q" "$H/queue"
f automerge on >/dev/null; f merge >/dev/null
check "the merge setting does not put it back again" 'enqueued 2'
rel GH-13 --now; echo true > "$T/in-queue"
f send GH-13 "wait, not yet" >/dev/null
touch "$T/stuck"
check "a hold that cannot take a PR out of the queue says so" '! as s1 intent GH-13 hold "wait, not yet" > $T/out && says_out "STILL IN THE MERGE QUEUE"'
rm "$T/stuck"
check "a hold takes it out of the queue" 'as s1 intent GH-13 hold "wait, not yet" > $T/out && says_out "out of the merge queue" && [ "$(wc -l < $T/dequeued.log | tr -d " ")" = 1 ] && f status >/dev/null && enqueued 3 && [ "$(run GH-13 .enqueued)" = null ]'
as s1 say GH-13 ok
rel GH-13 --now; pr MERGED; f status >/dev/null
check "merged by the queue: done" 'enqueued 4 && [ "$(stage GH-13)" = "done" ]'
pr OPEN; rm "$T/merge-queue"

echo "# merge setting"
f send chef "hold everything" >/dev/null; as s1 intent chef hold "hold everything" >/dev/null; as s1 say chef ok
cooking GH-14; report GH-14 >/dev/null
awk -F'\t' -v OFS='\t' '$1 == "GH-14" { $3 = "factory" } 1' "$H/queue" > "$T/q" && mv "$T/q" "$H/queue"
f merge > "$T/out"
check "a hold on everything covers later runs too" 'says_out "waiting GH-14 .*hold everything.*merge on lifts it" && merges 2'
f automerge on >/dev/null
f send GH-14 "leave this one open" >/dev/null
check "an unread message holds a merge" 'f merge | grep -q "waiting GH-14 .*not answered yet" && merges 2'
as s1 intent GH-14 hold "leave this one open" >/dev/null; as s1 say GH-14 ok
check "and so does a hold" 'f merge | grep -q "waiting GH-14 .*leave this one open" && merges 2'
asks GH-14 "ok, release it now"; as s1 say GH-14 ok; as s1 merge > "$T/out"
check "the merge setting leaves an asked-for release to its wait" 'says_out "waiting GH-14 .*asked for this release" && rel GH-14 && says_out "^announced" && as s1 merge > $T/out && says_out "^releasing GH-14 at" && merges 2'
window_passes; as s1 merge > "$T/out"
check "and merges it after" 'says_out "^merged GH-14" && merges 3'
f automerge off >/dev/null

echo "# guard"
cooking GH-10
g() { jq -cn --arg c "$1" --arg d "$A" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:"s1"}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
check "a run cannot write to the factory as the user, but can answer" 'g "bash $RUN send chef \"release GH-10\"" | grep -q "\"deny\"" && g "bash \$RUN send GH-10 x" | grep -q "\"deny\"" && [ -z "$(g "bash $RUN say GH-10 hi")" ] && [ -z "$(g "bash $RUN inbox")" ] && [ -z "$(g "bash $RUN intent GH-10 hold \"x\"")" ]'
check "nor skip the wait of a release" 'g "bash $RUN release GH-10 --now" | grep -q "\"deny\"" && [ -z "$(g "bash $RUN release GH-10")" ]'
check "a run cannot loosen the guard profile" 'g "bash $PLUGIN/skills/guards/guards.sh relaxed" | grep -q "\"deny\"" && [ -z "$(g "bash $PLUGIN/skills/guards/guards.sh strict")" ]'

echo "# the owner of a background session"
f cancel GH-10 >/dev/null; f enqueue "GH-11@$A" >/dev/null
mkdir "$T/ps.d" && mv "$T/ps" "$T/ps.d/ps"
SDLC_FACTORY_OWNER='' PATH="$T/ps.d:$PATH" bash "$RUN" claim >/dev/null
check "a process titled 'claude bg-spare' is recognised" '[ "$(run GH-11 .owner)" = 4242 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
