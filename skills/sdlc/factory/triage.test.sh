#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory"
export T SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$T/guard" SDLC_FACTORY_NO_OPEN=1 PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'disown "$owner"; kill "$owner" 2>/dev/null; rm -rf "${T:?}"' EXIT

mkdir -p "$T/bin" "$T/issues" "$T/userconfig" "$H"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/claude"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
n= filter=. prev=
for a in "$@"; do
  case "$a" in n=*) n=${a#n=} ;; esac
  [ "$prev" != --jq ] || filter=$a
  prev=$a
done
[ ! -f "$T/offline" ] || { echo "error connecting to api.github.com" >&2; exit 1; }
all() { cat "$T"/issues/* | jq -s 'sort_by(.number)'; }
case "$*" in
  *viewer*) all | jq '{data: {viewer: {login: "me"}, repository: {issues: {pageInfo: {hasNextPage: false}, nodes: map(select(.state == "OPEN")
      | {number, title, updatedAt, author: {login: .author}, labels: {nodes: (.labels | map({name: .}))}, comments: {totalCount: (.comments | length), nodes: (.comments | map({author: {login: .}}))}})}}}}' ;;
  *blockedBy*) jq '{data: {repository: {issue: {body: .body, blockedBy: {nodes: []}}}}}' "$T/issues/$n" ;;
  *issueOrPullRequest*) echo '{"data":{"repository":{"r1":{"number":1,"state":"OPEN"}}}}' ;;
  "issue list"*--search*) all | jq 'map(select(.state == "OPEN" and .card and (.labels | index("factory-ready") | not)) | {number, createdAt: .number})' | jq -r "$filter" ;;
  "issue list"*) all | jq 'map(select(.state == "OPEN" and (.labels | index("factory-ready"))) | {number, createdAt: .number})' | jq -r "$filter" ;;
  "issue view"*) jq '{state, stateReason: "", updatedAt, labels: (.labels | map({name: .}))}' "$T/issues/$3" | jq -r "$filter" ;;
  "pr view"*) echo '{"state":"OPEN","isDraft":false}' | jq -r "$filter" ;;
  "pr checks"*) echo "no checks reported" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/"*
NONE='{}'
issue() { jq -n --argjson n "$1" --argjson more "${2:-$NONE}" '{number: $n, title: "t\($n)", state: "OPEN", updatedAt: "2026-01-01T00:00:00Z", author: "me", labels: [], comments: [], body: "", card: true} + $more' > "$T/issues/$1"; }
only() { rm -rf "$H"/{queue,runs,stage,scope,auto,history.jsonl,messages.jsonl,strikes} "$T"/issues/*; mkdir -p "$H"/{runs,stage,scope,auto}; touch "$H/messages.jsonl"; echo on > "$H/mode"; echo "${MAX:-2}" > "$H/max"; }

git init -q -b main "$T/hub"
git -C "$T/hub" remote add origin git@github.com:org/hub.git
git -C "$T/hub" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git clone -q "$T/hub" "$T/other" 2>/dev/null
mkdir -p "$T/hub/.claude" "$T/other/.claude"
echo '{"tracker":"github"}' > "$T/hub/.claude/sdlc.json"
echo '{"tracker":"file"}' > "$T/other/.claude/sdlc.json"
f() { bash "$RUN" "$@"; }
sleep 300 & owner=$!
export SDLC_FACTORY_OWNER=$owner
taken() { f claim --factory 2>/dev/null | cut -f1,3 | paste -sd' ' - | tr '\t' :; }
GOOD='{"verdict":"good","why":"w","size":"S","model":"opus","sensitive":[]}'
scoped() { printf '# Brief: %s\ndo it\nSCOPE: %s\n' "$1" "${2:-$GOOD}" | f scope "$1@$T/hub"; }
queued() { cut -f1 "$H/queue" | grep -qx "$1"; }
asked() { f status | grep -q "^  $1 .*${2:-}"; }

echo "# the switch"
echo "$T/other" > "$H/watch"
only; issue 1
check "only for a watched repo" 'f triage on "$T/hub" | grep -q "not watched"; [ ! -s "$H/triage" ]'
check "only for GitHub issues" 'f triage on "$T/other" | grep -q "GitHub issues only"; [ ! -s "$H/triage" ]'
echo "$T/hub" >> "$H/watch"
check "off, nothing unlabelled is taken" '[ -z "$(taken)" ]'
f triage on "$T/hub" >/dev/null
check "status says where it is on" '[ "$(f status | grep -c "auto-triage")" = 1 ]'

echo "# what it takes"
only; for n in 1 2 3; do issue $n; done; issue 9 '{"labels":["factory-ready"]}'
f intake >/dev/null
check "free slots only, labelled tickets first, each scoped before a cook" '[ "$(taken)" = "GH-9:scope GH-1:scope" ] && ! queued GH-2'
only; f triage off "$T/hub" >/dev/null; f triage on "$T/hub" >/dev/null
MAX=3 only
issue 1 '{"author":"stranger"}'; issue 2 '{"comments":["me","stranger"]}'; issue 3 '{"labels":["ready-for-human"]}'
issue 4 '{"labels":["follow-up-of-follow-up"]}'; issue 5 '{"title":"Follow-ups from PR #3"}'; issue 6 '{"body":"Blocked by #1"}'
check "not what others wrote or commented on, what is held, or what waits" '[ -z "$(taken)" ]'
issue 7 '{"card":false}'; issue 8 '{"card":false,"labels":["review-follow-up"]}'
check "a review follow-up needs no card on the board, others do" '[ "$(taken)" = GH-8:scope ]'
only; issue 1; touch "$T/offline"
check "GitHub not answering takes nothing" '[ -z "$(taken)" ]'
rm "$T/offline"

echo "# the scoper decides"
only; issue 1; taken >/dev/null
out=$(scoped GH-1)
check "a small clear one gets its cook, whose brief says nobody approved it" 'grep -q "^GH-1 good: cook" <<<"$out" && grep -q "^Nobody read this ticket" "$(cut -f2 <<<"$out")"'
only; issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null; taken >/dev/null
check "a labelled one has no such line" '! grep -q "^Nobody read" "$(scoped GH-1 | cut -f2)"'
for case in '{"verdict":"detail","why":"unclear"}' '{"verdict":"stale","why":"done"}' "${GOOD/\"S\"/\"L\"}" "${GOOD/\[\]/[\"auth\"]}" '{"verdict":"good","why":"w","size":"S"}'; do
  only; issue 1; taken >/dev/null
  out=$(scoped GH-1 "$case")
  ! grep -q "^GH-1 deep" <<<"$out" || out=$(scoped GH-1 "$case")
  check "asks, without a strike: $case" 'grep -q "^GH-1 not taken, asked you: " <<<"$out" && ! queued GH-1 && [ ! -e $H/strikes ] && [ ! -e $T/guard/GH-1.unattended ] && [ ! -s $H/history.jsonl ] && asked GH-1'
done
only; issue 1; printf '# Brief: x\nSCOPE: %s\n' "$GOOD" | f scope "GH-1@$T/hub" >/dev/null
check "an earlier verdict from pick does not skip the gate" '[ "$(taken)" = GH-1:scope ]'

echo "# questions"
only; issue 1; taken >/dev/null; scoped GH-1 "${GOOD/\[\]/[\"auth\"]}" >/dev/null
check "one that was asked is not taken again" '[ -z "$(taken)" ] && asked GH-1 "touches auth"'
issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null
check "labelling it is the approval, with the brief it has" 'grep -q "^GH-1:cook" <<<"$(taken)" && ! asked GH-1'
only; issue 1; taken >/dev/null; for _ in 1 2; do scoped GH-1 '{"verdict":"detail","why":"unclear"}' >/dev/null; done
issue 1 '{"updatedAt":"2099-01-01T00:00:00Z"}'
check "an answer in the issue has it scoped again" '[ "$(taken)" = GH-1:scope ]'
MAX=3 only; for n in 1 2 3 4 5 6 7; do issue $n; done
for _ in 1 2 3; do for key in $(taken | tr ' ' '\n' | cut -d: -f1); do scoped "$key" '{"verdict":"stale","why":"unclear"}' >/dev/null; done; done
check "five open questions are enough" '[ -z "$(taken)" ] && [ "$(f status | grep -c "unclear")" -le 7 ] && [ "$(f status | grep -c "unclear")" -ge 5 ]'
issue 1 '{"state":"CLOSED"}'; issue 2 '{"state":"CLOSED"}'; issue 3 '{"state":"CLOSED"}'
taken >/dev/null
check "closing one ends its question" '! asked GH-1 && asked GH-4'

echo "# it never looks approved by hand"
only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null
handoff() { printf 'SDLC-HANDOFF: %s\n' "$1" | f finish GH-1 >/dev/null; }
handoff '{"pr":"","blockers":[{"blocker":"sensitive: the fix changes the login","fix":"decide"}]}'
check "the chef cannot answer a sensitive stop" 'grep -q "only the user" <<<"$(f resume GH-1 "go on")" && [ "$(cat $H/stage/GH-1)" = needs-you ]'
f send GH-1 "yes, change the login" >/dev/null
check "the user can" 'f resume GH-1 | grep -q "goes on"'
f claim --factory >/dev/null; handoff '{"pr":"","blockers":[{"blocker":"which color","fix":"decide"}]}'
check "any other stop is the chef's to answer" 'f resume GH-1 "blue" | grep -q "goes on"'
f claim --factory >/dev/null
touch "$H/automerge"
for case in '["auth"]:touches auth' 'null:did not say'; do
  echo "EXPO: {\"findings\":[],\"sensitive\":${case%%:*}}" | f expo GH-1 >/dev/null
  handoff '{"pr":"https://github.com/org/hub/pull/1","ci":"none","ticket":{"moved":true},"blockers":[]}'
  check "a finished PR waits for the user: ${case#*:}" 'grep -q "^waiting GH-1 .*${case#*:}" <<<"$(f merge)"'
done
rm "$H/automerge"
f retry GH-1 >/dev/null
check "a retry keeps the mark" '[ -f $H/auto/GH-1 ]'

echo "# switching it off"
MAX=1 only; issue 1; issue 2; taken >/dev/null
f triage off "$T/hub" >/dev/null
check "a verdict that comes after starts no cook" 'scoped GH-1 | grep -q "not taken: auto-triage is off" && ! queued GH-1'
f triage on "$T/hub" >/dev/null; f unwatch "$T/hub" >/dev/null
check "unwatching the repo ends it too" '[ ! -s "$H/triage" ]'

echo "# a run cannot feed it"
echo "$T/hub" | tee "$H/triage" >> "$H/watch"
touch "$SDLC_GUARD_DIR/GH-1.unattended"; printf '%s\n' "$T/hub/.git" > "$SDLC_GUARD_DIR/factory-GH-1.run"
g() { jq -cn --arg c "$1" --arg d "${2:-$T/hub}" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:""}' | bash "$PLUGIN/skills/sdlc/guard.sh" | grep -q '"deny"'; }
for cmd in "bash $RUN triage on" 'bash $RUN triage on' "gh issue create --title x --body y" "gh issue new -t x" 'gh api repos/$REPO/issues -f title=x' "gh issue edit 9 --remove-label follow-up-of-follow-up" "gh api -X DELETE repos/org/hub/issues/9/labels/review-follow-up"; do
  check "denies: $cmd" 'g "$cmd"'
done
for cmd in "bash $RUN triage off" "gh issue view 9" "gh issue comment 9 --body x" "gh issue list" "gh api repos/org/hub/issues" "bash /k/skills/deliver/follow-ups.sh file org/hub 9" "gh pr create --title 'gh issue create' --body x"; do
  check "allows: $cmd" '! g "$cmd"'
done
: > "$H/triage"
check "without auto-triage a run may open an issue" '! g "gh issue create --title x"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
