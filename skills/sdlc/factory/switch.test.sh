#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory" G="$T/guard"
export PLUGIN RUN T H G SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$G" SDLC_FACTORY_NO_OPEN=1 PATH="$T/bin:$PATH"
export SDLC_CONFIG_HOME="$T/userconfig"
export SDLC_FACTORY_PORT=$((20000 + RANDOM % 20000))
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER SDLC_MERGE_GATE
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'disown "$owner"; kill "$owner" "$(cat "$H/dashboard.pid" 2>/dev/null)" 2>/dev/null; rm -rf "$T"' EXIT

mkdir -p "$T/bin" "$G" "$T/kit"
echo '[]' > "$T/agents.json"
cat > "$T/bin/claude" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$T/claude.log"
case "$1" in
  --bg)
    [ ! -f "$T/untrusted" ] || { echo "Workspace not trusted" >&2; exit 1; }
    case " $* " in *" $H "*) echo "Added folder not trusted: $H" >&2; exit 1 ;; esac
    echo '[{"id":"abc12345","sessionId":"chef-1","name":"sdlc-factory","kind":"background","pid":1}]' > "$T/agents.json"
    printf 'Starting background service…\nbackgrounded · abc12345 · sdlc-factory\n' ;;
  agents) cat "$T/agents.json" ;;
  rm) echo '[]' > "$T/agents.json" ;;
esac
EOF
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$T/gh.log"
filter=. prev=
for a in "$@"; do [ "$prev" = --jq ] && filter=$a; prev=$a; done
case "$*" in
  "issue edit 9 "*) [ ! -f "$T/noedit" ] || { echo "no permission" >&2; exit 1; } ;;
  "issue list"*) jq -r "$filter" "$T/issues.json" ;;
  "pr view"*headRefOid*) jq -r "$filter" "$T/pr.json" ;;
  "pr view"*"id,baseRefName"*) echo "PR_1 main" ;;
  "pr view"*) jq -r "$filter" "$T/pr.json" ;;
  "pr checks"*) jq -r "$filter" "$T/checks.json" ;;
  "pr merge"*) echo "$*" >> "$T/merges.log" ;;
  "api graphql"*) ;;
  "api repos/"*pulls/*) jq -n '{number:3,html_url:"https://github.com/org/pots/pull/3",head:{sha:"aaa1"},base:{ref:"main"}}' | jq "$filter" ;;
  "api repos/"*branches*) echo false ;;
  "api repos/"*default_branch*) echo main ;;
  "api repos/"*) echo squash ;;
esac
EOF
cat > "$T/bin/acli" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *search*) echo "$*" >> "$T/jql.log"; cat "$T/jira.json" ;;
  *" view "*) cat "$T/jira-view.json" ;;
  *" edit "*)
    [ ! -f "$T/noedit" ] || exit 0
    while [ "$1" != --labels ]; do shift; done
    jq -n --arg l "$2" '{fields: {labels: ($l | split(","))}}' > "$T/jira-view.json" ;;
esac
EOF
cat > "$T/bin/sous" <<'EOF'
#!/usr/bin/env bash
case "$1" in tasks) cat "$T/sous.json" ;; edit) echo "$*" >> "$T/sous.log" ;; esac
EOF
chmod +x "$T/bin/"*

repo() {
  git init -q -b main "$T/$1"
  git -C "$T/$1" remote add origin "git@github.com:org/$1.git"
  git -C "$T/$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  mkdir -p "$T/$1/.claude"
  printf '%s' "$2" > "$T/$1/.claude/sdlc.json"
}
repo files '{"tracker":"file"}'
repo hub '{"tracker":"github"}'
repo hub2 '{"tracker":"github"}'
repo jira '{"tracker":"jira"}'
repo pots '{"tracker":"sous","sous":{"project":"POT"}}'
mkdir "$T/pots/.sdlc" && mv "$T/pots/.claude/sdlc.json" "$T/pots/.sdlc/config.json"
repo lin '{"tracker":"linear"}'
ticket() { mkdir -p "$T/files/.sdlc/tickets"; printf -- '---\ntitle: t\nstatus: %s\nlabels: %s\n---\n\nx\n' "$2" "$3" > "$T/files/.sdlc/tickets/LOCAL-$1.md"; }
f() { bash "$RUN" "$@"; }
stage() { cat "$H/stage/$1" 2>/dev/null; }
keys() { cut -f1 "$H/queue" | paste -sd' ' -; }
claimed() { cut -f1 | paste -sd' ' -; }
done_with() { printf 'SDLC-HANDOFF: {"pr":"%s","ci":"%s","ticket":{"moved":true},"review":{"needs_human":0},"blockers":[]}\n' "$2" "$3" | f finish "$1"; }
good_pr() { echo '{"headRefOid":"aaa1","state":"OPEN","isDraft":false,"mergeable":"MERGEABLE","reviewDecision":""}' > "$T/pr.json"; echo '[{"bucket":"pass"}]' > "$T/checks.json"; }
good_pr
sleep 300 & owner=$!
export SDLC_FACTORY_OWNER=$owner

ticket 1 todo "ready-for-agent"
ticket 5 todo "factory"
ticket 2 todo "ready-for-agent, factory-ready"
ticket 10 todo "factory-ready"
ticket 3 "done" "factory-ready"
echo '[{"number":9,"createdAt":"2026-02-01"},{"number":4,"createdAt":"2026-01-01"}]' > "$T/issues.json"

echo "# off by default"
check "intake and claim do nothing" '[ "$(f intake)" = "factory is off" ] && [ -z "$(f claim --factory 2>/dev/null)" ] && grep -q "^factory: off" <<<"$(f status)"'

echo "# on"
check "a dir that is no repo is refused" '! f on "$T/bin" 2>/dev/null && [ ! -f $H/mode ]'
touch "$T/untrusted"
check "a session that cannot start leaves the factory off" '! f on "$T/files" >/dev/null 2>&1 && [ ! -f $H/mode ]'
rm "$T/untrusted" "$T/claude.log"
git -C "$T/files" worktree add -q "$T/files-wt" -b side
out=$(cd "$T/files-wt" && bash "$RUN" on)
check "on from a worktree watches the main checkout" '[ "$(cat $H/watch)" = "$T/files" ]'
check "on starts one named session on a loop, 2 slots, away" 'grep -q "^--bg --name sdlc-factory --model fable --effort low /loop 15m /sdlc-kit:sdlc tick" $T/claude.log && [ "$(cat $H/max)" = 2 ] && [ -f $H/away ] && [ "$(cat $H/mode)" = on ] && [ "$(jq -r .mode $H/state.json)" = on ]'
f on "$T/hub" "$T/hub2" "$T/jira" "$T/pots" >/dev/null
check "a second on adds repos and starts no second session" '[ "$(wc -l < $H/watch | tr -d " ")" = 5 ] && [ "$(grep -c "^--bg" $T/claude.log)" = 1 ]'
check "unwatch drops one" 'f unwatch "$T/hub2" >/dev/null && ! grep -q hub2 $H/watch'

echo "# intake"
jq -n '[{key:"PROJ-1",fields:{description:{type:"doc",content:[{type:"bulletList",content:[{type:"listItem",content:[{type:"paragraph",content:[{type:"text",text:"Repo: org/jira"}]}]}]}]}}},
        {key:"PROJ-2",fields:{description:{type:"doc",content:[{type:"paragraph",content:[{type:"text",text:"Repo: my-org/jira"}]}]}}},
        {key:"PROJ-3",fields:{description:null}}]' > "$T/jira.json"
echo '[{"id":"POT-9","status":"todo","priority":"none"},{"id":"POT-10","status":"todo","priority":"high"},{"id":"POT-1","status":"done","priority":"urgent"}]' > "$T/sous.json"
f intake >/dev/null
check "takes only open labelled tickets, in order, from every tracker" '[ "$(keys)" = "LOCAL-2 LOCAL-10 GH-4 GH-9 PROJ-1 POT-10 POT-9" ]'
check "Jira takes only your own tickets" 'grep -q "assignee = currentUser()" $T/jql.log'
check "asks GitHub and Jira for the factory-ready label" 'grep -q -- "issue list --label factory-ready " $T/gh.log && grep -q "labels = \"factory-ready\"" $T/jql.log'
check "a second tick adds nothing" 'f intake | grep -q "no new tickets"'
echo '{"key":"GH-5","dir":"'"$T/hub2"'"}' >> "$H/history.jsonl"; echo '{"key":"POT-11","dir":"/elsewhere"}' >> "$H/history.jsonl"
echo '[{"number":5,"createdAt":"2026-03-01"}]' > "$T/issues.json"; echo '[{"id":"POT-11","status":"todo","priority":"none"}]' > "$T/sous.json"
f intake >/dev/null
check "a finished ticket is not taken again; the same issue number in another repo is" 'grep -q "^GH-5	$T/hub	" $H/queue && ! grep -q POT-11 $H/queue'
echo 'boom' > "$T/jira.json"
check "one failing tracker is named and does not stop the rest" 'ticket 11 todo factory-ready; out=$(f intake 2>&1); grep -q "skip $T/jira: boom" <<<"$out" && grep -q "^LOCAL-11" $H/queue'
echo '[]' > "$T/jira.json"

echo "# scoping"
scope() { local k=$1; shift; printf 'Looked.\nSCOPE: %s\n' "$*" | f scope "$k"; }
brief() { printf 'Read it all.\n# Brief: %s t\n## Steps\ncopy a.ts:3\nSCOPE: %s\n' "${1%%@*}" "$2" | f scope "$1"; }
check "backlog lists unlabelled open tickets that never ran" '[ "$(f backlog "$T/files" | cut -f1,3 | paste -sd" " -)" = "LOCAL-1	- LOCAL-5	-" ]'
check "backlog asks GitHub and Jira for tickets without the label" 'f backlog "$T/hub" "$T/jira" >/dev/null 2>&1; grep -q -- "--search -label:.factory-ready." $T/gh.log && grep -q "labels != .factory-ready." $T/jql.log'
echo '[{"id":"POT-20","status":"todo","priority":"none","labels":["factory-ready"]},{"id":"POT-21","status":"todo","priority":"none","labels":["chore"]}]' > "$T/sous.json"
check "backlog leaves out labelled Sous tasks" '[ "$(f backlog "$T/pots" | cut -f1)" = POT-21 ]'
out=$(scope "LOCAL-5@$T/files" '{"verdict":"stale","why":"done in a.ts:3"}')
check "scoping an idle ticket stores the verdict and queues nothing" '[ "$out" = "LOCAL-5 stale: done in a.ts:3" ] && ! grep -q LOCAL-5 $H/queue && f backlog "$T/files" | grep "^LOCAL-5" | grep -q stale'
check "an old verdict is not reused" 'jq ".at -= 300000" $H/scope/LOCAL-5.json > $T/s && mv $T/s $H/scope/LOCAL-5.json && f backlog "$T/files" | grep "^LOCAL-5" | grep -q -- "-$"'
check "no readable verdict, or a good one without its brief, needs detail" 'scope LOCAL-1@$T/files nonsense | grep -q "^LOCAL-1 detail: .*no verdict" && scope LOCAL-1@$T/files "{\"verdict\":\"good\",\"why\":\"w\"}" | grep -q "^LOCAL-1 detail: .*no brief"'
check "label marks a file ticket and keeps its other labels" 'f label "LOCAL-1@$T/files" | grep -q "labelled LOCAL-1" && grep -q "^labels: ready-for-agent, factory-ready$" $T/files/.sdlc/tickets/LOCAL-1.md'
check "label marks a GitHub issue, and says when it cannot" 'f label "GH-9@$T/hub" >/dev/null && grep -q "issue edit 9 --repo org/hub --add-label factory-ready" $T/gh.log && touch $T/noedit && ! f label "GH-9@$T/hub" 2>$T/err >/dev/null && grep -q "no permission" $T/err'
rm "$T/noedit"
check "label marks a Sous task" 'f label "POT-21@$T/pots" | grep -q "labelled POT-21" && grep -q "^edit POT-21 --add-label factory-ready$" $T/sous.log'
echo '{"fields":{"labels":["ops","ready-for-agent"]}}' > "$T/jira-view.json"
check "label marks a Jira ticket and keeps its other labels" 'f label "PROJ-7@$T/jira" | grep -q "labelled PROJ-7" && [ "$(jq -c .fields.labels $T/jira-view.json)" = "[\"ops\",\"ready-for-agent\",\"factory-ready\"]" ]'
echo '{"fields":{"labels":["ops"]}}' > "$T/jira-view.json"; touch "$T/noedit"
check "a Jira edit that did not stick is an error" '! f label "PROJ-7@$T/jira" >/dev/null 2>&1'
echo 'not signed in' > "$T/jira-view.json"; rm "$T/noedit"
check "an unreadable Jira ticket is never written" '! f label "PROJ-7@$T/jira" >/dev/null 2>&1 && grep -q "not signed in" $T/jira-view.json'
check "label sends Linear to its MCP" '! f label "LIN-1@$T/lin" 2>$T/err >/dev/null && grep -q "LIN-1: .*MCP" $T/err'
one=$(brief "GH-77@$T/hub" '{"verdict":"good","why":"w","size":"S","model":"sonnet"}')
two=$(printf '# Brief: other repo\nSCOPE: {"verdict":"good","why":"w","size":"M"}\n' | f scope "GH-77@$T/hub2")
check "the same issue number in two repos keeps both briefs" '[ "$(cut -f2 <<<"$one")" != "$(cut -f2 <<<"$two")" ] && grep -q "Brief: GH-77 t" "$(cut -f2 <<<"$one")" && grep -q "other repo" "$(cut -f2 <<<"$two")"'
check "a good ticket nobody claimed is not offered to a cook" 'grep -q "^GH-77 good, not claimed: sonnet	" <<<"$one" && ! grep -q "cook" <<<"$one"'
printf -- '---\ntitle: t\nstatus: done\n---\n' > "$T/files/.sdlc/tickets/LOCAL-1.md"

echo "# claim"
f enqueue "MAN-1@$T/hub" >/dev/null
check "the factory takes its own tickets, two at a time" '[ "$(f claim --factory | claimed)" = "LOCAL-2 LOCAL-10" ] && [ -f $G/LOCAL-2.away ]'
f on MAX=3 "$T/files" >/dev/null
check "a claimed ticket nobody scoped says so" '[ "$(cat $H/stage/LOCAL-2)" = preflight ] && [ ! -f $H/scope/LOCAL-2.json ]'
out=$(brief "LOCAL-2@$T/files" '{"verdict":"good","why":"w","size":"M","model":"sonnet"}')
check "a good verdict names the brief, and sonnet only cooks small tickets" '[ "$out" = "LOCAL-2 good: cook opus	$H/scope/LOCAL-2.md" ] && [ "$(cat $H/scope/LOCAL-2.md)" = "$(printf "# Brief: LOCAL-2 t\n## Steps\ncopy a.ts:3")" ] && [ "$(stage LOCAL-2)" = preflight ]'
check "a manual batch takes only its own" '[ "$(f claim | claimed)" = MAN-1 ]'
f cancel MAN-1 >/dev/null
check "away mode cannot be switched off under a running factory" 'f away off | grep -q "stays on" && [ -f $H/away ]'

echo "# drain after three in a row"
good=https://github.com/org/files/pull/1
done_with LOCAL-2 "" none >/dev/null; done_with LOCAL-2 "" none >/dev/null
check "the same ticket counts once" '[ "$(wc -l < $H/strikes | tr -d " ")" = 1 ]'
done_with LOCAL-10 "$good" pass >/dev/null
check "a ready ticket resets the count" '[ "$(stage LOCAL-10)" = ready ] && [ ! -f $H/strikes ]'
f claim --factory >/dev/null
done_with GH-4 "" none >/dev/null; done_with GH-9 "" none >/dev/null
out=$(done_with PROJ-1 "" none)
check "the third drains and says who needs you" 'grep -q "3 tickets in a row need you (GH-4 GH-9 PROJ-1)" <<<"$out" && [ "$(cat $H/mode)" = draining ]'
check "a drained factory says so" 'grep -q "factory drained" <<<"$out"'
check "draining claims nothing" '[ -z "$(f claim --factory 2>/dev/null)" ] && [ "$(f intake)" = "factory is draining" ]'
f dashboard >/dev/null; dash=$(cat "$H/dashboard.pid")
f settle >/dev/null
check "settle leaves nothing armed or running" '[ -z "$(ls $G)" ] && [ ! -f $H/mode ] && [ ! -f $H/away ] && [ ! -f $H/dashboard.pid ] && ! kill -0 $dash 2>/dev/null && [ "$(cat $T/agents.json)" = "[]" ] && [ ! -f $H/chef ]'
check "queued tickets stay parked, and a manual claim leaves them" 'grep -q "^POT-10" $H/queue && [ -z "$(f claim | claimed)" ]'
f retry GH-4 >/dev/null
check "retry with the factory off hands the ticket to a manual claim" '[ "$(f claim | claimed)" = GH-4 ]'
f cancel GH-4 >/dev/null
ticket 30 todo factory-ready; ticket 31 todo factory-ready
f on MAX=1 "$T/files" >/dev/null; rm -f "$H/scope/"*
for k in $(cut -f1 "$H/queue"); do f cancel "$k" >/dev/null; done
f intake "LOCAL-30@$T/files" "LOCAL-31@$T/files" >/dev/null; f claim --factory >/dev/null
for _ in 1 2; do scope "LOCAL-30@$T/files" '{"verdict":"detail","why":"open choice"}' >/dev/null; done
f off now >/dev/null; f retry LOCAL-30 >/dev/null
check "a detail ticket retried with the factory off is scoped before it is cooked" '[ "$(f claim | cut -f1,3)" = "LOCAL-30	scope" ] && brief "LOCAL-30@$T/files" "{\"verdict\":\"good\",\"why\":\"w\"}" | grep -q "good: cook opus	$H/scope/LOCAL-30.md"'
f cancel LOCAL-30 >/dev/null; f retry LOCAL-30 >/dev/null
check "a good one retried with the factory off keeps its brief" '[ "$(f claim | cut -f1,3,4)" = "LOCAL-30	cook opus	$H/scope/LOCAL-30.md" ]'
f cancel LOCAL-30 >/dev/null; f cancel LOCAL-31 >/dev/null
f enqueue "MAN-2@$T/hub" >/dev/null; f claim >/dev/null
check "scoping a ticket a manual run holds leaves that run alone" 'scope "MAN-2@$T/hub" "{\"verdict\":\"stale\",\"why\":\"done\"}" >/dev/null; [ "$(stage MAN-2)" = preflight ] && [ -f $G/MAN-2.unattended ]'
f cancel MAN-2 >/dev/null
for k in POT-10 POT-9; do f retry "$k" >/dev/null; done
sed -i.bak -E "s/^(POT-(10|9)	.*	)retry$/\1factory/" "$H/queue"

echo "# a claimed ticket that is not worth cooking"
f on MAX=1 "$T/files" >/dev/null; rm -f "$H/scope/"*
check "claim says it needs scoping" '[ "$(f claim --factory | cut -f1,3)" = "POT-10	scope" ]'
f cancel POT-10 > "$T/out"
check "cancel names the scoper too" 'grep -q "scope-POT-10" $T/out'
out=$(brief "POT-10@$T/pots" '{"verdict":"good","why":"w","size":"S","model":"sonnet"}')
check "a ticket cancelled while it was scoped is not cooked" '! grep -q "cook" <<<"$out" && [ "$(stage POT-10)" = cancelled ]'
rm -f "$H/scope/"*; f retry POT-10 >/dev/null; f claim --factory >/dev/null
echo "guard: a denied read" > "$G/POT-10.denied"
scope "POT-10@$T/pots" '{"verdict":"detail","why":"unclear"}' >/dev/null
scope "POT-10@$T/pots" '{"verdict":"detail","why":"open choice","questions":[{"question":"Which color?","recommend":"blue"},"Which size?"]}' >/dev/null
check "a detail verdict keeps its questions, whatever their shape" 'jq -r "[.blockers[] | .blocker + \" \" + .fix] | join(\" \")" $H/runs/POT-10.json | grep -q "open choice.*Which color. blue Which size.*retry POT-10"'
f retry POT-10 >/dev/null
check "retry after answering has the ticket scoped again" '[ "$(f claim --factory | cut -f1,3)" = "POT-10	scope" ]'
echo "guard: a denied read" > "$G/POT-10.denied"
brief "POT-10@$T/pots" '{"verdict":"good","why":"w","size":"S","model":"sonnet"}' >/dev/null
check "a denial during scoping is not held against the cook" '[ ! -f $G/POT-10.denied ] && [ "$(stage POT-10)" = preflight ]'
rm -f "$H/scope/"*; f off now >/dev/null; f on MAX=1 "$T/files" >/dev/null; f claim --factory >/dev/null
check "a stale one ends needs-you without a cook, disarmed" 'scope POT-10@$T/pots "{\"verdict\":\"stale\",\"why\":\"done in b.ts:9\"}" | grep -q "POT-10 needs-you" && [ ! -f $G/POT-10.unattended ] && jq -r ".blockers[0]|.blocker+.fix" $H/runs/POT-10.json | grep -q "done in b.ts:9.*retry POT-10"'
check "retry is the user saying run it: not scoped again" 'f retry POT-10 >/dev/null && [ "$(f claim --factory | cut -f1,3)" = "POT-10	cook opus" ]'
f off now >/dev/null; f on MAX=1 "$T/files" >/dev/null
brief "POT-10@$T/pots" '{"verdict":"good","why":"w","size":"S","model":"sonnet"}' >/dev/null
check "a briefed ticket goes straight to its cook, also after a retry" '[ "$(f claim --factory | cut -f1,3,4)" = "POT-10	cook sonnet	$H/scope/POT-10.md" ] && f cancel POT-10 >/dev/null && f retry POT-10 >/dev/null && [ "$(f claim --factory | cut -f3,4)" = "cook sonnet	$H/scope/POT-10.md" ]'
f off now >/dev/null

echo "# off"
f on "$T/files" "$T/hub" >/dev/null
check "the session asks for the other watched repos only" '[ "$(grep "^--bg" $T/claude.log | head -1 | grep -c add-dir)" = 0 ] && grep "^--bg" $T/claude.log | tail -1 | grep -q -- "--add-dir $T/hub" && ! grep "^--bg" $T/claude.log | grep -q -- "--add-dir $T/files\b"'
f off now >/dev/null
f on "$T/files" >/dev/null
check "parked tickets resume" '[ "$(f claim --factory | claimed)" = "POT-10 POT-9" ]'
check "off drains while runs are live, and settle waits" 'f off | grep -q "finishing POT-10 POT-9" && ! f settle >/dev/null && [ -f $G/POT-10.unattended ]'
check "on while draining takes work again" 'f on "$T/files" >/dev/null && [ "$(cat $H/mode)" = on ]'
check "off now removes the session, parks its runs and leaves nothing armed" 'f off now | grep -q "factory off" && grep -q "^rm abc12345" $T/claude.log && [ "$(stage POT-10)" = queued ] && [ -z "$(ls $G)" ] && [ ! -f $H/mode ]'
check "off when off" '[ "$(f off | head -1)" = "factory is off" ]'

echo "# merge setting"
f on "$T/files" >/dev/null
f claim --factory >/dev/null
done_with POT-10 https://github.com/org/pots/pull/3 pass >/dev/null
check "off by default: ready PRs are left alone" 'f merge | grep -q "leaves ready PRs to you" && [ ! -f $T/merges.log ]'
f automerge on >/dev/null
jq '.reviewDecision = "REVIEW_REQUIRED"' "$T/pr.json" > "$T/p" && mv "$T/p" "$T/pr.json"
check "waits for a required review" 'f merge | grep -q "waiting POT-10 .*REVIEW_REQUIRED" && [ ! -f $T/merges.log ]'
good_pr; echo '[{"bucket":"pending"}]' > "$T/checks.json"
check "waits for checks" 'f merge | grep -q "waiting POT-10 .*checks: pending"'
good_pr; echo '{"words":"never merge","kind":"prohibition","actions":["merge"],"targets":["org/pots"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add >/dev/null
bash "$PLUGIN/skills/guards/guards.sh" off asks >/dev/null
check "obeys a recorded prohibition with the asks guard off" 'f merge | grep -q "never merge" && ! grep -q "org/pots" $T/merges.log 2>/dev/null'
rm -rf "$SDLC_KIT_HOME/asks"
bash "$PLUGIN/skills/guards/guards.sh" on review >/dev/null
check "the review guard asks for a review instead of merging" 'f merge | grep -q "^review POT-10 .*has no review of its current head" && ! grep -q "org/pots" $T/merges.log 2>/dev/null'
bash "$PLUGIN/skills/guards/guards.sh" off review >/dev/null
check "merges a ready PR once, pinned to its head" 'f merge | grep -q "^merged POT-10" && f merge | wc -l | grep -qx " *0" && [ "$(grep -c "pull/3\|3 --repo org/pots.*aaa1" $T/merges.log)" = 1 ]'

echo "# a background session that changed process"
jq '.owner = 999999 | .session = "chef-1"' "$H/runs/POT-9.json" > "$T/r" && mv "$T/r" "$H/runs/POT-9.json"
f claim --factory >/dev/null
check "its run is not started twice" '[ "$(stage POT-9)" = preflight ]'
echo '[]' > "$T/agents.json"
check "with the session gone the run is requeued" 'f claim --factory | grep -q "^POT-9"'

echo "# guard"
g() { jq -cn --arg c "$1" --arg d "$2" --arg s "$3" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:$s}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
rm -f "$G"/*
CLAUDE_CODE_SESSION_ID=chef-1 bash -c '. "$PLUGIN/skills/sdlc/lib.sh"; arm_marker factory-POT-9.run "$T/pots"' >/dev/null
check "a run's repo is guarded from another repo's cwd" 'g "gh pr merge 3 --repo org/pots" "$T/files" chef-1 | grep -q "\"deny\"" && g "gh pr merge https://github.com/org/pots/pull/3" "$T/files" chef-1 | grep -q "\"deny\""'
check "other repos and other sessions are not" '[ -z "$(g "gh pr merge 3 --repo org/hub" "$T/files" chef-1)" ] && [ -z "$(g "gh pr merge 3 --repo org/pots" "$T/files" other)" ]'
cat > "$T/approvals" <<EOF
bash $RUN label GH-1@/x
RUN=$RUN; bash \$RUN label GH-1@/x
gh issue edit 1 --add-label factory-ready
gh issue edit 1 --add-label "bug,factory-ready"
gh issue -R org/pots edit 1 --add-label factory-ready
gh -R org/pots issue edit 1 --add-label factory-ready
gh issue create --title "a; b" --label factory-ready
gh issue create -t t -lfactory-ready
n="12"; gh issue edit "\$n" --add-label factory-ready
echo "x" && gh issue edit 1 --title "y" --add-label factory-ready
echo "it's" ; gh issue edit 1 --title 'x' --add-label factory-ready
echo "x" && sous edit POT-1 --notes "y" --label factory-ready
echo "a" && gh api "repos/org/pots/issues/1/labels" -f "labels[]=factory-ready"
gh issue create --title "Fix" --body "one; two factory-ready" --label factory-ready
gh issue edit \$(cat n) --add-label factory-ready
gh issue edit \`cat n\` --add-label factory-ready
gh issue edit 1 2>&1 --add-label factory-ready
out="\$(gh issue edit "\$n" --title "x y" --add-label factory-ready)"
bash -c 'gh issue edit 1 --add-label factory-ready'
"\$(command -v sous)" edit POT-1 --add-label factory-ready
echo 1 2 | xargs -I{} gh issue edit {} --add-label factory-ready
gh api repos/org/pots/issues/1/labels -flabels[]=factory-ready
echo '{"labels":["factory-ready"]}' | gh api repos/org/pots/issues/1/labels --input -
bash \$RUN label "\$k@/x"
bash "\$RUN" label \$picked
gh issue create --title t --label factory-ready
gh issue create --title t -l factory-ready
gh api repos/org/pots/issues/1/labels -f labels[]=factory-ready
sous edit POT-1 --label factory-ready
sous add POT t --label=factory-ready
acli jira workitem edit --key P-1 --yes --labels "ops, factory-ready"
acli jira workitem create --summary t --label factory-ready
bash $PLUGIN/skills/sdlc/ticket-file.sh . label LOCAL-1 factory-ready
EOF
cat > "$T/harmless" <<EOF
gh issue edit 1 --add-label bug
bash $RUN scope GH-1@/x
gh issue list --label factory-ready
gh issue list --label factory-ready && gh issue edit 9 --add-label bug
gh api --method GET repos/org/pots/issues -f labels=factory-ready
git commit -m "Pin label react@18"
git commit -m "Say how gh issue edit 1 --add-label factory-ready works"
gh pr create --title "label GH-1@/x" --body "run \\\`gh issue edit 1 --add-label factory-ready\\\` yourself; done"
gh issue edit 9 --add-label bug # not factory-ready
gh api repos/org/pots/pulls/1/comments/2/replies -f body="the labels helper now skips factory-ready"
gh api graphql -f query='{ repository { issues(labels: ["factory-ready"]) { totalCount } } }'
git commit -m 'Say how \`gh issue edit 1 --add-label factory-ready\` works'
gh issue edit 1 --remove-label factory-ready
gh api -X DELETE repos/org/pots/issues/1/labels/factory-ready
gh issue create --title "explain factory-ready" --label docs
sous tasks POT --label factory-ready
acli jira workitem search --jql "labels = factory-ready"
bash $PLUGIN/skills/sdlc/ticket-file.sh . labelled factory-ready
EOF
check "a run cannot approve tickets for the factory" '(while read -r c; do g "$c" "$T/pots" chef-1 | grep -q "\"deny\"" || { echo "allowed: $c"; exit 1; }; done < $T/approvals)'
check "a run may read, remove and mention the label" '(while read -r c; do [ -z "$(g "$c" "$T/pots" chef-1)" ] || { echo "denied: $c"; exit 1; }; done < $T/harmless)'
check "a heredoc body is prose, and what follows it is not" '[ -z "$(g "$(printf "gh pr create --body-file - <<\"EOF\"\ndon'"'"'t run gh issue edit 1 --add-label factory-ready\nEOF")" "$T/pots" chef-1)" ] && g "$(printf "git commit -m \"\$(cat <<\"EOF\"\nit isn'"'"'t\nEOF\n)\"\ngh issue edit 1 --add-label factory-ready")" "$T/pots" chef-1 | grep -q "\"deny\""'
long=$(for _ in $(seq 900); do printf 'A line with "quotes", \047more\047 and factory-ready; then some | text\n'; done)
start=$SECONDS
check "a 60 KB command is checked well inside the hook timeout" 'g "$(printf "gh pr create --body \047%s\047" "$(tr -d "\047" <<<"$long")")" "$T/pots" chef-1 >/dev/null; [ $((SECONDS - start)) -lt 5 ]'
for before in 'grep -q foo <<<"foobar"' 'n=$((1<<2))' '((n = 1<<2))' "$(printf "cat <<'PR-BODY'\nhi\nPR-BODY")" "$(printf 'cat <<NEVER\nhi')"; do
  after=$before
  check "a label write after ${before%%$'\n'*} is caught" 'g "$(printf "%s\ngh issue edit 1 --add-label factory-ready" "$after")" "$T/pots" chef-1 | grep -q "\"deny\""'
done
check "labels in JSON fed to gh api are caught" 'g "$(printf "gh api repos/org/pots/issues/1 -X PATCH --input - <<\"EOF\"\n{\"labels\":[\"factory-ready\"]}\nEOF")" "$T/pots" chef-1 | grep -q "\"deny\""'
printf '#!/bin/sh\nexit 2\n' > "$T/bin/awk"; chmod +x "$T/bin/awk"
check "a guard that cannot read the command denies the label" 'g "gh issue edit 1 --add-label factory-ready" "$T/pots" chef-1 | grep -q "\"deny\"" && [ -z "$(g "gh pr view 1" "$T/pots" chef-1)" ]'
rm "$T/bin/awk"
check "a label flag on its own line is caught" 'g "gh issue edit 1 \\
  --add-label factory-ready" "$T/pots" chef-1 | grep -q "\"deny\""'
check "a run cannot switch the factory or merging on, but can settle" 'g "bash $RUN on" "$T/pots" chef-1 | grep -q "\"deny\"" && g "bash $RUN automerge on" "$T/pots" chef-1 | grep -q "\"deny\"" && g "bash $RUN decide on" "$T/pots" chef-1 | grep -q "\"deny\"" && [ -z "$(g "bash $RUN decide" "$T/pots" chef-1)" ] && [ -z "$(g "bash $RUN settle" "$T/pots" chef-1)" ]'

F="$PLUGIN/skills/sdlc/factory"
cat > "$T/on" <<EOF
cd $F && bash run.sh decide on
cd $F; ./run.sh on $T/pots
bash $RUN "decide" on
bash "$RUN" 'on'
bash "$RUN" on && git commit -m "Switch it on"
bash \$RUN decide on; gh pr view 1
export H="$H"; cat x > "\${H}/mode"
R=$RUN; bash \$R automerge on
echo ok && (cd $F && bash "run.sh" triage "on" $T/pots)
touch $H/decide
touch ~/.claude/sdlc-factory/automerge
if true; then touch "\$HOME/.claude/sdlc-factory/decide"; fi
touch "\${SDLC_FACTORY_HOME:-\$HOME/.claude/sdlc-factory}/decide"
H=~/.claude/sdlc-factory; touch \$H/decide
cd ~/.claude/sdlc-factory && touch decide
: > $H/automerge
echo on>$H/mode
echo $T/pots >> "$H/triage"
echo $T/pots | tee -a $H/watch
cp /dev/null $H/decide 2>/dev/null
sed -i '' s/off/on/ $H/mode
bash -c "touch $H/decide"
EOF
cat > "$T/fine" <<EOF
bash $RUN decide off
bash $RUN decide
bash $RUN away on
cd $F && bash run.sh status
cat $H/mode
sed --quiet 1p $H/watch
cat $H/decide 2>/dev/null
[ -f $H/automerge ] && echo merges
grep -n touch $H/watch
cp $H/watch $T/copy
cat $H/triage > $T/copy
rm -f $H/decide
bash $PLUGIN/skills/sdlc/chain/run.sh on slug $T/pots
touch decide src/watch
cd services/factory && ./run.sh on
cat ~/.claude/sdlc-factory/queue > \$TMP/mode
cat $H/queue > "\$TMP/watch"
touch ~/Development/sdlc-factory/decide
git commit -m "Say what \$RUN decide on does"
git add . && git commit -m "Say what bash $RUN decide on does"
gh pr create --title x --body "Type bash $RUN triage on yourself"
echo x > mode
git commit -m "Say how run.sh decide on works, and touch ~/.claude/sdlc-factory/decide"
EOF
while IFS= read -r cmd; do check "a run cannot: $cmd" 'g "$cmd" "$T/pots" chef-1 | grep -q "\"deny\""'; done < "$T/on"
while IFS= read -r cmd; do check "a run still can: $cmd" '[ -z "$(g "$cmd" "$T/pots" chef-1)" ]'; done < "$T/fine"
check "a run still can describe it at length" '[ -z "$(g "$(printf "gh pr create --title x --body \"\$(cat <<%bEOF%b\nThe user types bash $RUN decide on\nEOF\n)\"" "\x27" "\x27")" "$T/pots" chef-1)" ]'
check "nor from a directory of its own choosing" 'g "touch decide" "$H" chef-1 | grep -q "\"deny\"" && g "bash run.sh on" "$F" chef-1 | grep -q "\"deny\""'
writes() { jq -cn --arg p "$1" --arg s "$2" '{tool_name:"Write",tool_input:{file_path:$p},cwd:"/",session_id:$s}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
check "nor with the Write tool" 'writes "$H/decide" chef-1 | grep -q "\"deny\"" && [ -z "$(writes "$T/decide" chef-1)" ]'
check "the user's own session can" '[ -z "$(g "cd $F && bash run.sh decide on" "$T" mine)" ] && [ -z "$(writes "$H/decide" mine)" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
