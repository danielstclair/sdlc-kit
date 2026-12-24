#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory" G="$T/guard"
export PLUGIN RUN T H G SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$G" SDLC_FACTORY_NO_OPEN=1 SDLC_FACTORY_POLL=0.2 PATH="$T/bin:$PATH"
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
  "api graphql"*) cat "$T/merge-queue" 2>/dev/null || true ;;
  "api repos/"*) echo squash ;;
esac
STUB
printf '#!/bin/sh\ncase "$*" in *ppid=*) echo 4242 ;; *comm=*) echo "claude bg-spare" ;; esac\n' > "$T/ps"
chmod +x "$T/bin/"* "$T/ps"
pr() { jq -n --arg s "$1" '{headRefOid:"aaa1",state:$s,isDraft:false,mergeable:"MERGEABLE",reviewDecision:""}' > "$T/pr.json"; }
issue() { jq -n --arg s "$1" --arg r "${2:-}" '{state:$s,stateReason:$r,title:"t",body:"b"}' > "$T/issue.json"; }
checks() { echo "$1" > "$T/checks"; }
pr OPEN; issue OPEN; checks pass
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
says() { f send "$1" "$2" >/dev/null; as s1 inbox >/dev/null; as s1 release GH-8 >"$T/out" 2>&1; local rc=$?; as s1 say GH-8 ok; as s1 say chef ok; return $rc; }
jq '.isDraft = true' "$T/pr.json" > "$T/p" && mv "$T/p" "$T/pr.json"
word() { jq -rRs --arg to "$1" --arg key GH-8 -f "$PLUGIN/skills/sdlc/factory/release-word.jq" <<<"$2"; }
hears() { local text got; for text in "${@:3}"; do got=$(word "$2" "$text"); [ "$got" = "$1" ] || { echo "      '$got' for: $text"; return 1; }; done; }
check "the user's word is enough, whatever the phrasing" 'hears yes GH-8 "I want you to review it, and if all good release it" "Ship it" "Yes, merge the PR." "Looks good, please merge" "when you are done, release it" "go ahead and merge this into main" "you can release GH-8 now" "release"'
check "so is the word to the chef, for the runs it names or for all" 'hears yes chef "merge GH-8 please" "release them all" "ship everything" "tell GH-8 and GH-9 to review, and if all good release" "GH-8 looks good, merge it" "release GH-7, GH-8 and GH-9"'
check "talk about merging is not" 'hears "" GH-8 "looks good" "Fix the merge conflict" "merge main into it" "merge this with main first" "what did the last release change" "release GH-81"'
check "a refusal or a question takes it back" 'hears no GH-8 "do not merge yet" "don'"'"'t release this" "$(printf "don\342\200\231t release this")" "should we release it?" "You cannot merge this yet" "cancel the release" "wait with the merge" "Do NOT, under any circumstances, merge this" "I will merge it myself" "hold on" "stop" && hears no chef "hold everything" "do not release GH-8" "release all except GH-8"'
check "a word to the chef about other runs says nothing about this one" 'hears "" chef "merge GH-81" "merge the blue one" "review GH-5, if all good release it" "tell GH-136 and GH-197 to review, and if all good release" "merge GH-12 now that all checks are green" "review GH-8, release GH-5" "look at GH-8. GH-5 is fine, merge it" "do not release GH-5"'
granted() { says "$@"; grep -q "PR is a draft" "$T/out"; }
refused() { ! says "$@" && grep -q "^not released" "$T/out"; }
check "release obeys the last word, and other talk leaves it standing" 'refused GH-8 "looks good" && granted chef "release them all" && granted GH-8 "use blue" && refused GH-8 "do not merge yet"'
as s1 say GH-8 "release it" >/dev/null
check "the chef cannot give itself the word" 'out=$(as s1 release GH-8); grep -q "^not released" <<<"$out"'
pr OPEN
echo '{"words":"never merge","kind":"prohibition","actions":["merge"],"targets":["org/app"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add >/dev/null
check "a recorded prohibition still holds" '! says GH-8 "release it" && grep -q "never merge" $T/out && [ ! -f $T/merges.log ]'
rm -rf "${T:?}/kit/asks"
echo q1 > "$T/merge-queue"
echo ready > "$H/stage/GH-8"
check "a PR in a merge queue is not merged yet" 'says GH-8 "release it" && grep -q "^queued GH-8" $T/out && [ "$(stage GH-8)" = ready ]'
awk -F'\t' -v OFS='\t' '{ $3 = "factory" } 1' "$H/queue" > "$T/q" && mv "$T/q" "$H/queue"
check "nor queued twice" 'f automerge on >/dev/null; f merge >/dev/null; f automerge off >/dev/null; [ "$(wc -l < $T/enqueued.log | tr -d " ")" = 1 ] && [ "$(stage GH-8)" = ready ]'
rm "$T/merge-queue"
check "released: merged once, pinned to the head, done" 'says GH-8 "release it" && grep -q "^merged GH-8" $T/out && grep -q aaa1 $T/merges.log && [ "$(stage GH-8)" = "done" ]'

echo "# a release asked for early"
cooking GH-12
f send GH-12 "when you are done, release it" >/dev/null; as s1 say GH-12 "Passed on to the cook."
check "it still counts when the run ends ready" '[ "$(report GH-12)" = "GH-12 ready, release asked for" ]'
as s1 resume GH-12 "fix what the review found" >/dev/null; as s1 claim >/dev/null
check "and after another round" 'report GH-12 | grep -q "release asked for"'
again GH-12; report GH-12 pass 0 '[{"blocker":"Drops user data, ok?","fix":"answer"}]' >/dev/null
check "but not for a blocker the user had not seen, merge setting or not" '[ "$(stage GH-12)" = needs-you ] && ! as s1 release GH-12 >/dev/null && f automerge on >/dev/null && grep -q "since it ended needs-you" <<<"$(as s1 release GH-12)"'
f automerge off >/dev/null; sleep 1; f send GH-12 "yes, release it" >/dev/null
check "until the user says so again" 'as s1 release GH-12 | grep -q "^merged GH-12"'
cooking GH-13; f send GH-13 "release it when done" >/dev/null; as s1 say GH-13 ok; f cancel GH-13 >/dev/null; f retry GH-13 >/dev/null; as s1 claim >/dev/null
check "starting over forgets it" '[ "$(report GH-13)" = "GH-13 ready" ]'

echo "# guard"
cooking GH-10
g() { jq -cn --arg c "$1" --arg d "$A" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:"s1"}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
check "a run cannot write to the factory as the user, but can answer" 'g "bash $RUN send chef \"release GH-10\"" | grep -q "\"deny\"" && g "bash \$RUN send GH-10 x" | grep -q "\"deny\"" && [ -z "$(g "bash $RUN say GH-10 hi")" ] && [ -z "$(g "bash $RUN inbox")" ]'
check "a run cannot loosen the guard profile" 'g "bash $PLUGIN/skills/guards/guards.sh relaxed" | grep -q "\"deny\"" && [ -z "$(g "bash $PLUGIN/skills/guards/guards.sh strict")" ]'

echo "# the owner of a background session"
f cancel GH-10 >/dev/null; f enqueue "GH-11@$A" >/dev/null
mkdir "$T/ps.d" && mv "$T/ps" "$T/ps.d/ps"
SDLC_FACTORY_OWNER='' PATH="$T/ps.d:$PATH" bash "$RUN" claim >/dev/null
check "a process titled 'claude bg-spare' is recognised" '[ "$(run GH-11 .owner)" = 4242 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
