#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory"
export T RUN SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$T/guard" SDLC_FACTORY_NO_OPEN=1 PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'kill "$owner" 2>/dev/null; rm -rf "${T:?}"' EXIT

mkdir -p "$T/bin" "$T/issues" "$T/userconfig" "$H"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/claude"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
n= filter=. prev= title= parent= label=
for a in "$@"; do
  case "$a" in n=*) n=${a#n=} ;; esac
  case "$prev" in --jq) filter=$a ;; --title) title=$a ;; --parent) parent=$a ;; --label) label=$a ;; esac
  prev=$a
done
[ ! -f "$T/offline" ] || { echo "error connecting to api.github.com" >&2; exit 1; }
all() { cat "$T"/issues/* | jq -s 'sort_by(.number)'; }
case "$*" in
  *subIssues*) all | jq --argjson n "$n" '{data: {repository: {issue: {subIssues: {nodes: map(select(.parent == $n))}}}}}' ;;
  *blockedBy*) jq '{data: {repository: {issue: {body, blockedBy: {nodes: []}}}}}' "$T/issues/$n" ;;
  *issueOrPullRequest*) all | jq --arg q "$*" '{data: {repository: (map(select(.number as $n | $q | contains("r\($n):")) | {key: "r\(.number)", value: {number, state}}) | from_entries)}}' ;;
  "issue view"*) jq -r "$filter" "$T/issues/$3" ;;
  "issue create"*)
    [ ! -f "$T/cancel-failing" ] || [ "$(cat "$T/left")" -gt 0 ] || { rm "$T/cancel-failing"; bash "$RUN" cancel GH-1 >/dev/null; }
    [ ! -f "$T/left" ] || { left=$(cat "$T/left"); [ "$left" -gt 0 ] || { echo "HTTP 502" >&2; exit 1; }; echo $((left - 1)) > "$T/left"; }
    n=$(($(cat "$T/last") + 1)); echo "$n" > "$T/last"
    jq -n --argjson n "$n" --argjson p "$parent" --arg t "$title" --arg l "$label" --rawfile b /dev/stdin '{number: $n, title: $t, body: $b, state: "OPEN", stateReason: "", labels: [{name: $l}], parent: $p}' > "$T/issues/$n"
    [ ! -f "$T/cancel" ] || { rm "$T/cancel"; bash "$RUN" cancel GH-1 >/dev/null; }
    [ ! -f "$T/lost" ] || { rm "$T/lost"; echo timeout >&2; exit 1; }
    echo "https://github.com/org/hub/issues/$n" ;;
  "issue close"*) echo "$*" >> "$T/closed"; jq '.state = "CLOSED"' "$T/issues/$3" > "$T/new" && mv "$T/new" "$T/issues/$3" ;;
esac
EOF
chmod +x "$T/bin/"*
git init -q -b main "$T/hub"
git -C "$T/hub" remote add origin git@github.com:org/hub.git
git -C "$T/hub" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$T/hub/.claude"; echo '{"tracker":"github"}' > "$T/hub/.claude/sdlc.json"
f() { bash "$RUN" "$@"; }
sleep 300 & owner=$!
disown "$owner"
export SDLC_FACTORY_OWNER=$owner
echo on > "$H/mode"; echo 2 > "$H/max"; echo "$T/hub" > "$H/watch"; echo OPEN > "$T/blocker"
GOOD='{"verdict":"good","why":"w","size":"S","model":"opus","sensitive":[]}'
ASK='{"verdict":"detail","why":"open choice","questions":["Which color? Blue."]}'
scope() { printf 'Looked.\nSCOPE: %s\n' "$2" | f scope "$1@$T/hub"; }
echo 20 > "$T/last"
BIG=$'big\n\n## Acceptance criteria\nAC1 — It works\n- Then it shows\n\n## Testing\nx'
SAME=$'## Acceptance criteria\nAC1 — It works\n- Then it shows'
issue() { jq -n --argjson n "$1" --arg b "${2:-$BIG}" '{number: $n, title: "t\($n)", body: $b, state: "OPEN", stateReason: "", labels: [{name: "factory-ready"}]}' > "$T/issues/$1"; }
set_issue() { jq "$2" "$T/issues/$1" > "$T/new" && mv "$T/new" "$T/issues/$1"; }
take() { issue "$@"; f intake "GH-$1@$T/hub" >/dev/null; f claim --factory >/dev/null; scope "GH-$1" "$ASK" >/dev/null; }
SPLIT='{"verdict":"split","why":"two steps","size":"L"}'
plan() { local n=0 t; { echo Looked.; for t in "${@:2}"; do n=$((n + 1)); printf '# Part %s: %s\n## Context\nabout %s\n%s\n' "$n" "$t" "$t" "${CRITERIA-$SAME}"; done; printf 'SCOPE: %s\n' "$SPLIT"; } | f scope "$1@$T/hub"; }
split() { f split "$1@$T/hub" 2>/dev/null; }
next() { f claim --factory 2>/dev/null | cut -f1,3 | paste -sd' ' - | tr '\t' :; }
stage() { cat "$H/stage/$1"; }
field() { jq -r "$2" "$T/issues/$1"; }
striking() { grep -qx "$1" "$H/strikes" 2>/dev/null; }
only() { rm -rf "$H"/{queue,runs,stage,scope,strikes,history.jsonl} "$T"/issues/* "$T/left"; mkdir -p "$H"/{runs,stage,scope}; echo 20 > "$T/last"; echo on > "$H/mode"; }

echo "# splitting"
take 1
check "a planned split asks for the split, and no cook" '[ "$(plan GH-1 "Add the model" "Show it")" = "GH-1 split" ] && [ "$(stage GH-1)" = preflight ] && [ "$(cat $T/last)" = 20 ]'
out=$(split GH-1)
check "files a sub-issue for each part" 'grep -q "^GH-1 split into GH-21 GH-22$" <<<"$out" && [ "$(field 21 .title)" = "Add the model" ] && [ "$(field 22 .parent)" = 1 ] && grep -q "about Show it" <<<"$(field 22 .body)"'
check "each blocked by the one before" '! grep -q "Blocked by" <<<"$(field 21 .body)" && grep -qx "Blocked by #21" <<<"$(field 22 .body)"'
check "no part is labelled as approved by the user" '! grep -q factory-ready <<<"$(field 21 ".labels[].name")"'
check "the ticket frees its slot without a strike or a question" '[ "$(stage GH-1)" = split ] && ! striking GH-1 && [ ! -e $T/guard/GH-1.unattended ] && f status | grep -q "runs as GH-21, GH-22"'
check "the parts run in order" '[ "$(next)" = GH-21:scope ]'
f finish GH-21 <<<'SDLC-HANDOFF: {"pr":""}' >/dev/null; set_issue 21 '.state = "CLOSED"'
check "the second once the first is closed" '[ "$(next)" = GH-22:scope ]'
f intake >/dev/null; check "the ticket stays open until all are" '[ "$(field 1 .state)" = OPEN ] && [ "$(stage GH-1)" = split ]'
check "it cannot be sent on itself" 'grep -q "was split: its parts are" <<<"$(f resume GH-1 go)" && [ "$(stage GH-1)" = split ]'
scope GH-22 "$ASK" >/dev/null
check "a part is not split again" 'grep -q "detail: too big for one PR, and not split: it is itself a part" <<<"$(plan GH-22 a b)" && [ "$(stage GH-22)" = needs-you ]'
set_issue 22 '.state = "CLOSED"'; f intake >/dev/null
check "all done closes the ticket and names them" '[ "$(field 1 .state)" = CLOSED ] && [ "$(stage GH-1)" = "done" ] && grep -q "Done in #21, #22" "$T/closed"'

echo "# cut off in between"
only; take 1; plan GH-1 a b c >/dev/null; echo 1 > "$T/left"; split GH-1 >/dev/null
check "GitHub failing stops it with what to do" '[ "$(stage GH-1)" = needs-you ] && grep -q "stopped at part 2" $H/runs/GH-1.json'
rm "$T/left"; f retry GH-1 >/dev/null
check "a retry goes on with the split" '[ "$(next)" = GH-1:split ]'
split GH-1 >/dev/null
check "and files no part twice" '[ "$(cat $T/last)" = 23 ] && [ "$(stage GH-1)" = split ]'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null; rm "$H"/scope/GH-1.*.parts/filed; echo preflight > "$H/stage/GH-1"; split GH-1 >/dev/null
check "a part it did not write down is found on the ticket" '[ "$(cat $T/last)" = 22 ]'
sed -i.bak '/^GH-22/d' "$H/queue"; rm "$H/stage/GH-22"; f intake >/dev/null
check "a part missing from the queue is queued again" 'cut -f1 "$H/queue" | grep -qx GH-22'
kill "$owner"; wait "$owner" 2>/dev/null; sleep 300 & owner=$!; disown "$owner"; export SDLC_FACTORY_OWNER=$owner
only; take 1; plan GH-1 a b >/dev/null; kill "$owner"; wait "$owner" 2>/dev/null; sleep 300 & owner=$!; disown "$owner"; export SDLC_FACTORY_OWNER=$owner
check "a session that died before the split does it" '[ "$(next)" = GH-1:split ]'

only; take 1; plan GH-1 a b >/dev/null; echo 0 > "$T/left"; split GH-1 >/dev/null; rm "$T/left"
f send GH-1 "Do it in one PR." >/dev/null; f resume GH-1 >/dev/null; out=$(f claim --factory)
check "an answer to a stopped split is read before anything is filed" '[ "$(cut -f3 <<<"$out")" = deep ] && grep -q "user: Do it in one PR" "$(cut -f4 <<<"$out")"'
plan GH-1 a b >/dev/null; echo 0 > "$T/left"; split GH-1 >/dev/null; rm "$T/left"; jq '.at -= 400000' "$H"/scope/GH-1.*.json > "$T/v"; cp "$T/v" "$(ls "$H"/scope/GH-1.*.json)"
f send GH-1 "Leave out the export." >/dev/null; f resume GH-1 >/dev/null
check "however old the plan is" '[ "$(next)" = GH-1:deep ]'
check "and the deeper look decides again" '[ "$(plan GH-1 a b)" = "GH-1 split" ]'
touch "$T/lost"; split GH-1 >/dev/null; f send GH-1 "Other way." >/dev/null; f resume GH-1 >/dev/null; next >/dev/null; plan GH-1 c d >/dev/null; out=$(split GH-1)
check "an issue of an earlier plan is not taken for a part, but named" '[ "$(field 22 .title)" = c ] && grep -q "earlier plan.*#21" <<<"$out" && ! cut -f1 "$H/queue" | grep -qx GH-21'
only; take 1; plan GH-1 a b >/dev/null
echo 1 > "$T/left"; split GH-1 >/dev/null; rm "$T/left"; f send GH-1 "no" >/dev/null
check "once a part is filed only retry or cancel apply" 'grep -q "half split" <<<"$(f resume GH-1)"'

echo "# the user takes it back"
only; take 1; plan GH-1 a b c >/dev/null; touch "$T/cancel"; out=$(split GH-1)
check "a cancel while it is filed stops it and names what is there" '[ "$(cat $T/last)" = 21 ] && [ "$(stage GH-1)" = cancelled ] && grep -q "already filed.*GH-21" <<<"$out" && [ -z "$(next)" ]'
only; take 1; plan GH-1 a b c >/dev/null; echo 1 > "$T/left"; split GH-1 >/dev/null
check "so does one after it stopped half way" 'grep -q "already filed.*GH-21" <<<"$(f cancel GH-1)" && grep -q "already filed.*GH-21" <<<"$(f status)"'
only; take 1; plan GH-1 a b c >/dev/null; echo 1 > "$T/left"; touch "$T/cancel-failing"
check "and one that lands while GitHub fails" 'grep -q "already filed.*GH-21" <<<"$(split GH-1)" && [ "$(stage GH-1)" = cancelled ]'
only; take 1; plan GH-1 a b >/dev/null; mkdir "$H/lock"; echo "$owner" > "$H/lock/pid"; split GH-1 > "$T/out" & while [ "$(cat "$H"/scope/GH-1.*.parts/filed 2>/dev/null | wc -l)" -lt 2 ]; do sleep 0.02; done; sleep 0.5
before=$(stage GH-1); echo cancelled > "$H/stage/GH-1"; rm -rf "${H:?}/lock"; wait $!
check "and one just before the parts are queued" '[ "$before" = preflight ] && [ "$(stage GH-1)" = cancelled ] && grep -q "already filed.*GH-22" "$T/out" && ! grep -q "^GH-2" "$H/queue"'
only; take 1; plan GH-1 a b c d e f g h >/dev/null; split GH-1 > "$T/out" & while ! grep -q "^GH-21	" "$H/queue"; do sleep 0.02; done; f cancel GH-1 >/dev/null; wait $!
check "so does one while its parts are queued" '[ "$(cut -f1 "$H/queue" | grep "^GH-2" | while read -r k; do stage "$k"; done | sort -u)" = cancelled ]'
check "and status says what is filed" 'grep -q "GH-1  factory: .*already filed" <<<"$(f status)"'
only; take 1; plan GH-1 a b c >/dev/null; touch "$T/cancel"; split GH-1 >/dev/null; set_issue 21 '.state = "CLOSED" | .stateReason = "NOT_PLANNED"'; f retry GH-1 >/dev/null; next >/dev/null; split GH-1 >/dev/null
check "a part the user closed in between is not skipped over" '[ "$(stage GH-1)" = needs-you ] && grep -q "part 1, #21, is closed as not planned" "$H/runs/GH-1.json" && [ -z "$(next)" ]'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null; f cancel GH-1 >/dev/null; f cancel GH-22 >/dev/null; f retry GH-1 >/dev/null; next >/dev/null
check "a part cancelled by name stays cancelled, even after the ticket was" 'grep -q "GH-22 stays cancelled" <<<"$(split GH-1)" && [ "$(stage GH-21)" = queued ]'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null; next >/dev/null; f cancel GH-1 >/dev/null; f cancel GH-21 >/dev/null; f retry GH-1 >/dev/null; next >/dev/null
check "a part the user cancelled is named when the ticket is split again" 'grep -q "GH-21 stays cancelled" <<<"$(split GH-1)" && grep -q "GH-21 stays cancelled" <<<"$(f status)"'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null; f cancel GH-21 >/dev/null; jq '.ended -= 100000' "$H/runs/GH-21.json" > "$T/new"; mv "$T/new" "$H/runs/GH-21.json"; f status >/dev/null; f cancel GH-1 >/dev/null; f retry GH-1 >/dev/null; next >/dev/null
check "also once it left the queue, with the command that works then" '! grep -q "^GH-21" "$H/queue" && grep -q "GH-21 stays cancelled.*: /sdlc GH-21 runs it" <<<"$(split GH-1)"'
only; mkdir -p "$T/two"; printf 'GH-21\t%s\tb1\n' "$T/two" > "$H/queue"; echo cancelled > "$H/stage/GH-21"; take 1; plan GH-1 a b >/dev/null
check "but not another repo's ticket of the same number" '! grep -q "stays cancelled" <<<"$(split GH-1)"'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null
check "a split ticket cannot be retried" 'grep -q "was split" <<<"$(f retry GH-1)" && [ "$(stage GH-1)" = split ]'
f cancel GH-1 >/dev/null; f retry GH-1 >/dev/null; next >/dev/null; split GH-1 >/dev/null
check "cancelled and retried, its parts run again" '[ "$(stage GH-21)$(stage GH-22)" = queuedqueued ] && [ "$(cat $T/last)" = 22 ]'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null
for k in GH-21 GH-22; do echo ready > "$H/stage/$k"; done; f clear >/dev/null
check "clearing keeps it until its parts are closed" 'cut -f1 "$H/queue" | grep -qx GH-1'
only; take 1; plan GH-1 a b >/dev/null; echo off > "$H/mode"
check "with the factory off it says when the parts start" 'grep -q "once the factory is on" <<<"$(split GH-1)"'
only; take 1; plan GH-1 a b >/dev/null; set_issue 1 '.labels = []'; split GH-1 >/dev/null
check "a ticket no longer labelled is not split" '[ "$(cat $T/last)" = 20 ] && [ "$(stage GH-1)" = needs-you ]'
only; take 1; plan GH-1 a b c >/dev/null; split GH-1 >/dev/null; next >/dev/null
out=$(f cancel GH-1)
check "cancelling it cancels the queued parts and names the running one" '[ "$(stage GH-22)$(stage GH-23)" = cancelledcancelled ] && [ "$(stage GH-21)" = preflight ] && grep -q "GH-21, a part of GH-1, is still running" <<<"$out"'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null; set_issue 1 '.state = "CLOSED" | .stateReason = "NOT_PLANNED"'; f intake >/dev/null
check "so does closing it" '[ "$(stage GH-1)$(stage GH-22)" = cancelledcancelled ]'
only; take 1; plan GH-1 a b >/dev/null; split GH-1 >/dev/null; set_issue 21 '.state = "CLOSED"'; set_issue 22 '.state = "CLOSED" | .stateReason = "NOT_PLANNED"'; : > "$T/closed"; f intake >/dev/null
check "a part the user dropped leaves closing the ticket to them" '[ "$(stage GH-1)" = "done" ] && [ ! -s "$T/closed" ] && grep -q "#22 as not planned" $H/runs/GH-1.json'

echo "# only a split that asks for the same"
asks() { only; issue 1 "$1"; f intake "GH-1@$T/hub" >/dev/null; f claim --factory >/dev/null; scope GH-1 "$ASK" >/dev/null; CRITERIA=$2; out=$(plan GH-1 a b); unset CRITERIA; }
blocker() { jq -r '.blockers[0] | .blocker + " " + .fix' "$H/runs/GH-1.json"; }
TWO=$'## Acceptance criteria\n- [ ] One thing.\n- [ ] Two  things\n\n## Notes\nn'
asks "$TWO" $'## Acceptance criteria\nAC1 — one thing\nAC2 — two things\n## Testing\nnew'
check "other numbering, case and spacing are the same criteria" '[ "$out" = "GH-1 split" ]'
asks "$TWO" $'## Acceptance criteria\n- [ ] One thing.'
check "a dropped one is asked about, and nothing is filed" '[ "$(stage GH-1)" = needs-you ] && blocker | grep -q "Left out or reworded: two things. Is that right" && ! split GH-1 >/dev/null && [ "$(cat $T/last)" = 20 ] && ! striking GH-1'
check "the chef cannot answer it" 'grep -q "only the user" <<<"$(f resume GH-1 yes)"'
DROPS=$'## Acceptance criteria\n- [ ] One thing.'
yes() { blocker | sed -nE 's/.*answer "(yes [0-9]+)".*/\1/p'; }
answers() { f send GH-1 "$1" >/dev/null; f resume GH-1 >/dev/null; next; }
again() { CRITERIA=$DROPS; plan GH-1 a b; unset CRITERIA; }
check "a no has it planned again, and the same plan asked again" '[ "$(answers "No. Do not drop two things.")" = GH-1:deep ] && again | grep -q "GH-1 needs-you" && [ "$(stage GH-1)" = needs-you ]'
check "a bare yes names no plan" 'answers yes >/dev/null; again | grep -q "GH-1 needs-you"'
check "nor does a no that quotes the answer" 'code=$(yes); [ -n "$code" ] && [ "$(answers "no, not $code")" = GH-1:deep ] && again >/dev/null'
code=$(yes); f send GH-1 "$code" >/dev/null; f send GH-1 "wait, keep both" >/dev/null; f resume GH-1 >/dev/null
check "a later word takes a yes back" '[ "$(next)" = GH-1:deep ] && again >/dev/null'
check "the yes for this plan files exactly it, without another look" '[ "$(answers "Yes ${code#yes }.")" = GH-1:split ] && grep -q "split into GH-21 GH-22" <<<"$(split GH-1)" && ! grep -qi "two things" <<<"$(field 21 .body)"'
asks "$TWO" "$DROPS"; code=$(yes); answers "keep both" >/dev/null; CRITERIA=$'## Acceptance criteria\n- [ ] Two things'; plan GH-1 a b >/dev/null; unset CRITERIA
check "and not another plan" '[ "$(yes)" != "$code" ] && [ "$(answers "$code")" = GH-1:deep ]'
asks "$TWO" $'## Acceptance criteria\n- [ ] One thing.\n- [ ] Two things\n- [ ] Three things'
check "so is an added one" 'blocker | grep -q "New: three things"'
asks $'## Acceptance criteria\n### AC1 — one\n```\n# x\n```\n### AC2 — two\n## Notes' $'## Acceptance criteria\n### AC1 — one\n```\n# x\n```'
check "criteria below their own headings and code are read too" 'blocker | grep -q "reworded: two"'
asks "Just prose." "$TWO"
check "a ticket without criteria is asked about" 'blocker | grep -q "no Acceptance criteria section"'

echo "# what is not split"
only; take 1
check "a split without parts asks how, without noise" 'out=$(plan GH-1 2>&1) && ! grep -q "No such" <<<"$out" && grep -q "How should it be split" $H/runs/GH-1.json'
only; take 1
check "one part is no split" 'grep -q "not split: it would take 1 parts" <<<"$(plan GH-1 a)" && [ "$(stage GH-1)" = needs-you ]'
only; issue 1; f intake "GH-1@$T/hub" >/dev/null; f claim --factory >/dev/null
check "the first look never splits: it asks for the deeper one" 'grep -q "^GH-1 deep	" <<<"$(plan GH-1 a b)"'
only; take 1; plan GH-1 a b >/dev/null
echo '{"permissions":{"deny":["Bash(gh issue create:*)"]}}' > "$T/hub/.claude/settings.json"; split GH-1 >/dev/null; rm "$T/hub/.claude/settings.json"
check "a rule of the repo against new issues holds" '[ "$(cat $T/last)" = 20 ] && [ "$(stage GH-1)" = needs-you ] && grep -q "1. a 2. b" $H/runs/GH-1.json'
only; issue 1
check "pick gets no split" 'plan GH-1 a b >/dev/null; [ "$(cat $T/last)" = 20 ] && ! split GH-1 >/dev/null'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
