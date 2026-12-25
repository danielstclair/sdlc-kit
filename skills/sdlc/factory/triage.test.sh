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
  "issue view"*) jq '{state, stateReason: "", updatedAt, labels: (.labels | map({name: .})), author: {login: .author}, comments: (.comments | map({author: {login: .}}))}' "$T/issues/$3" | jq -r "$filter" ;;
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
for case in '{"verdict":"detail","why":"unclear"}' '{"verdict":"stale","why":"done"}' "${GOOD/\"S\"/\"L\"}" "${GOOD/\[\]/[\"auth\"]}" "${GOOD/\[\]/[{\"area\":\"auth\"\}]}" '{"verdict":"good","why":"w","size":"S"}'; do
  only; issue 1; taken >/dev/null
  out=$(scoped GH-1 "$case")
  ! grep -q "^GH-1 deep" <<<"$out" || out=$(scoped GH-1 "$case")
  check "asks, without a strike: $case" 'grep -q "^GH-1 not taken, asked you: " <<<"$out" && ! queued GH-1 && [ ! -e $H/strikes ] && [ ! -e $T/guard/GH-1.unattended ] && [ ! -s $H/history.jsonl ] && asked GH-1'
done
only; issue 1; taken >/dev/null; issue 1 '{"comments":["stranger"]}'
check "nor when somebody else commented meanwhile" 'grep -q "^GH-1 not taken, asked you: somebody else" <<<"$(scoped GH-1)"'
only; issue 1; taken >/dev/null; f cancel GH-1 >/dev/null; scoped GH-1 "${GOOD/\[\]/[\"auth\"]}" >/dev/null; f retry GH-1 >/dev/null
check "a verdict that came while it was cancelled is no way around it" '[ "$(taken)" = GH-1:scope ]'
only; issue 1; taken >/dev/null; f send GH-1 "use blue" >/dev/null; scoped GH-1 '{"verdict":"stale","why":"done"}' >/dev/null
check "no message is left waiting for a ticket that is gone" '! f status | grep -q "^unanswered"'
only; issue 1; printf '# Brief: x\nSCOPE: %s\n' "$GOOD" | f scope "GH-1@$T/hub" >/dev/null
check "an earlier verdict from pick does not skip the gate" '[ "$(taken)" = GH-1:scope ]'

echo "# questions"
only; issue 1; taken >/dev/null; scoped GH-1 "${GOOD/\[\]/[\"auth\"]}" >/dev/null
check "one that was asked is not taken again" '[ -z "$(taken)" ] && asked GH-1 "touches auth"'
issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null
check "labelling it is the approval, with the brief it has" 'grep -q "^GH-1:cook" <<<"$(taken)" && ! asked GH-1'
only; issue 1; taken >/dev/null; scoped GH-1 '{"verdict":"stale","why":"done"}' >/dev/null
issue 1 '{"updatedAt":"2099-01-01T00:00:00Z","comments":["stranger"]}'
check "somebody else's comment is no answer" '[ -z "$(taken)" ] && asked GH-1 done'
issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null
check "labelling an outdated one runs it anyway" 'grep -q "^GH-1:cook" <<<"$(taken)"'
only; issue 1; taken >/dev/null; for _ in 1 2; do scoped GH-1 '{"verdict":"detail","why":"unclear"}' >/dev/null; done
issue 1 '{"updatedAt":"2099-01-01T00:00:00Z"}'
check "an answer in the issue has it scoped again" '[ "$(taken)" = GH-1:scope ]'
MAX=3 only; for n in 1 2 3 4 5 6 7; do issue $n; done
for _ in 1 2 3; do for key in $(taken | tr ' ' '\n' | cut -d: -f1); do scoped "$key" '{"verdict":"stale","why":"unclear"}' >/dev/null; done; done
check "five open questions are enough" '[ -z "$(taken)" ] && [ "$(f status | grep -c "unclear")" = 5 ]'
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
echo 'EXPO: {"findings":[],"sensitive":[]}' | f expo GH-1 >/dev/null
jq '.warnings = ["expo-stale: the PR diff changed after the expediter checked it"]' "$H/runs/GH-1.json" > "$T/r" && cp "$T/r" "$H/runs/GH-1.json"; echo ready > "$H/stage/GH-1"
check "so does one that changed after the expediter read it" 'grep -q "^waiting GH-1 .*changed after the expediter" <<<"$(f merge)"'
rm "$H/automerge"
f resume GH-1 "blue" >/dev/null
check "a cook that goes on is told too" 'grep -q "^Nobody read this ticket" "$(f claim --factory | cut -f4)"'
f retry GH-1 >/dev/null
check "a retry keeps the mark" '[ -f $H/auto/GH-1 ]'

only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null; f cancel GH-1 >/dev/null; f retry GH-1 >/dev/null
issue 1 '{"comments":["stranger"]}'
check "a comment by somebody else counts at every new start" '[ "$(taken)" = GH-1:scope ]'
only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null; f cancel GH-1 >/dev/null; f retry GH-1 >/dev/null
issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null
check "once labelled, its brief no longer says that nobody approved it" '! grep -q "Not approved" "$(f claim --factory | cut -f4)"'
only; issue 1; taken >/dev/null; touch "$T/offline"
check "GitHub not answering is no question" 'grep -q "not taken: GitHub did not answer" <<<"$(scoped GH-1 2>/dev/null)" && ! asked GH-1'
rm "$T/offline"
check "it is looked at again" '[ "$(taken)" = GH-1:scope ]'
only; issue 8 '{"card":false,"labels":["review-follow-up"]}'; taken >/dev/null; scoped GH-8 "${GOOD/\[\]/[\"auth\"]}" >/dev/null
issue 8 '{"card":false,"labels":["review-follow-up","factory-ready"]}'; sed -i.bak 's/and (.labels | index("factory-ready"))))/and .card and (.labels | index("factory-ready"))))/' "$T/bin/gh"; f intake >/dev/null
check "labelling a question runs it even without a card" 'grep -q "^GH-8:cook" <<<"$(taken)" && [ ! -f $H/auto/GH-8 ]'

only; issue 8 '{"card":false,"labels":["review-follow-up"]}'; issue 1 '{"author":"stranger"}'; taken >/dev/null; scoped GH-8 "${GOOD/\[\]/[\"auth\"]}" >/dev/null
issue 8 '{"card":false,"labels":["review-follow-up","factory-ready"],"body":"Blocked by #1"}'
check "a labelled question still waits for its blocker" '[ -z "$(taken)" ] && queued GH-8'
only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null
jq '.pass = {pr: "https://github.com/org/hub/pull/5"} | .owner = 99999999' "$H/runs/GH-1.json" > "$T/r"; cp "$T/r" "$H/runs/GH-1.json"
issue 1 '{"comments":["stranger"]}'
check "a run with a PR is kept when somebody else comments" '[ -z "$(taken)" ] && [ "$(cat $H/stage/GH-1)" = needs-you ] && f status | grep -q "pull/5"'
f send GH-1 "go on" >/dev/null; f resume GH-1 >/dev/null
check "and goes on once the user says so" '[ "$(taken)" = "GH-1:resume opus" ]'

only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null; f cancel GH-1 >/dev/null; f retry GH-1 >/dev/null; issue 1 '{"labels":["factory-ready"]}'
check "a label intake has not seen yet is no reason to ask" '[ "$(taken)" = "GH-1:cook opus" ]'
only; issue 1; taken >/dev/null; scoped GH-1 '{"verdict":"stale","why":"done"}' >/dev/null
printf 'GH-1\t%s\tb1\n' "$T/other" > "$H/queue"; taken >/dev/null
check "a question stays when another repo runs the same number" 'asked GH-1'

work="$T/hub/.claude/worktrees/GH-1"; mkdir -p "$work"
only; issue 1
check "an issue somebody already works on here is left alone" '[ -z "$(taken)" ]'
begun() { rmdir "$work"; only; issue 1; taken >/dev/null; mkdir "$work"; }
begun; touch "$T/offline"; scoped GH-1 >/dev/null 2>&1; rm "$T/offline"
check "one with work stays queued when GitHub does not answer" 'queued GH-1 && [ -f $H/auto/GH-1 ] && [ "$(cat $H/stage/GH-1)" = queued ]'
begun; scoped GH-1 '{"verdict":"detail","why":"unclear","questions":["Which color?"]}' >/dev/null
scoped GH-1 '{"verdict":"detail","why":"unclear","questions":["Which color?"]}' >/dev/null
check "and stops with its questions when only the user can go on" 'queued GH-1 && [ "$(cat $H/stage/GH-1)" = needs-you ] && f status | grep -q "Which color" && ! asked GH-1 && ! grep -qx GH-1 "$H/strikes"'
rm -r "$work"
only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null; jq '.pass = {pr: "https://github.com/org/hub/pull/5"} | .owner = 99999999' "$H/runs/GH-1.json" > "$T/r"; cp "$T/r" "$H/runs/GH-1.json"
rm -f "$H"/scope/GH-1.*; taken >/dev/null; touch "$T/offline"; scoped GH-1 >/dev/null 2>&1; rm "$T/offline"
check "so does one with only a PR" 'queued GH-1'
MAX=3 only; for n in 1 2 3 4; do issue $n; done; taken >/dev/null
for n in 1 2 3; do scoped GH-$n >/dev/null; jq '.pass = {pr: "https://github.com/org/hub/pull/5"} | .owner = 99999999' "$H/runs/GH-$n.json" > "$T/r"; cp "$T/r" "$H/runs/GH-$n.json"; issue $n '{"comments":["stranger"]}'; done
check "a factory that starts draining takes nothing new" '[ -z "$(taken)" ] && [ "$(cat $H/mode)" = draining ] && ! queued GH-4'

echo "# switching it off"
MAX=1 only; issue 1; issue 2; taken >/dev/null
f triage off "$T/hub" >/dev/null
check "a verdict that comes after starts no cook" 'scoped GH-1 | grep -q "not taken: auto-triage is off" && ! queued GH-1'
only; issue 1; f triage on "$T/hub" >/dev/null; taken >/dev/null; scoped GH-1 >/dev/null
jq '.handoff.pr = "https://github.com/org/hub/pull/1"' "$H/runs/GH-1.json" > "$T/r" && cp "$T/r" "$H/runs/GH-1.json"; echo queued > "$H/stage/GH-1"
f triage off "$T/hub" >/dev/null
check "one with a PR stays queued" 'queued GH-1 && [ -f $H/auto/GH-1 ]'
issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null
check "labelling a queued one approves it" 'queued GH-1 && [ ! -f $H/auto/GH-1 ]'
f triage on "$T/hub" >/dev/null; only; issue 1; taken >/dev/null; scoped GH-1 '{"verdict":"stale","why":"done"}' >/dev/null; f triage off "$T/hub" >/dev/null
check "its questions go too" '! asked GH-1'
f triage on "$T/hub" >/dev/null
check "and come back with it" 'asked GH-1'
f triage off "$T/hub" >/dev/null; printf 'GH-1\t%s\tb1\n' "$T/other" > "$H/queue"; f triage on "$T/hub" >/dev/null
check "also while another repo runs the same number" 'asked GH-1'
: > "$H/queue"; issue 1 '{"labels":["factory-ready"]}'; f intake >/dev/null; f triage off "$T/hub" >/dev/null; f triage on "$T/hub" >/dev/null
check "but not one the user approved" '! asked GH-1'
jq -nc --arg d "$T/hub" '{key: "GH-1", dir: $d}' > "$H/history.jsonl"; printf 'GH-1\t%s\tb1\n' "$T/other" > "$H/queue"; f triage off "$T/hub" >/dev/null; f triage on "$T/hub" >/dev/null
check "nor once it ran, whatever another repo runs" '! asked GH-1'
only; issue 8 '{"card":false,"labels":["review-follow-up","factory-ready"]}'
check "an approved follow-up is never taken as unapproved" '[ -z "$(taken)" ] && [ ! -f $H/auto/GH-8 ]'
only; issue 1; taken >/dev/null; scoped GH-1 '{"verdict":"stale","why":"done"}' >/dev/null
f triage off "$T/hub" >/dev/null
f triage on "$T/hub" >/dev/null; only; issue 1; taken >/dev/null; scoped GH-1 >/dev/null; handoff '{"pr":"","blockers":[{"blocker":"which color","fix":"decide"}]}'
f send GH-1 blue >/dev/null; f resume GH-1 >/dev/null; f triage off "$T/hub" >/dev/null
check "one the user already answered stays queued" 'queued GH-1'
f triage on "$T/hub" >/dev/null; f unwatch "$T/hub" >/dev/null
check "unwatching the repo ends it too" '[ ! -s "$H/triage" ]'

echo "# a run cannot feed it"
echo "$T/hub" | tee "$H/triage" >> "$H/watch"
touch "$SDLC_GUARD_DIR/GH-1.unattended"; printf '%s\n' "$T/hub/.git" > "$SDLC_GUARD_DIR/factory-GH-1.run"
g() { jq -cn --arg c "$1" --arg d "${2:-$T/hub}" --arg s "${3:-}" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:$s}' | bash "$PLUGIN/skills/sdlc/guard.sh" | grep -q '"deny"'; }
for cmd in "bash $RUN triage on" 'bash $RUN triage on' "gh issue create --title x --body y" "gh issue new -t x" 'gh api repos/$REPO/issues -f title=x' "gh issue edit 9 --remove-label follow-up-of-follow-up" "gh api -X DELETE repos/org/hub/issues/9/labels/review-follow-up" \
  'gh issue create --title x --body "see https://github.com/cli/cli/issues/3 and repos/a/b"' 'gh issue create --repo "org/hub" --title x' "gh issue create -R github.com/org/hub -t x" \
  'gh issue create --title x --body "https://github.com/cli/cli/issues/3 breaks us"' 'gh issue create --title x --body "repos/a/b is broken"' "gh issue transfer 3 org/hub -R a/b" \
  "gh api repos/{owner}/{repo}/issues -f title=x" "gh api -X DELETE repos/:owner/:repo/issues/9/labels/review-follow-up" \
  "gh issue edit https://github.com/org/hub/issues/9 --remove-label review-follow-up && gh pr view 3 --repo a/b"; do
  check "denies: $cmd" 'g "$cmd"'
done
printf '%s\n' "$T/hub/.git" s1 > "$SDLC_GUARD_DIR/factory-GH-1.run"
git clone -q "$T/hub" "$T/third" 2>/dev/null; git -C "$T/third" remote set-url origin git@github.com:org/third.git
touch "$SDLC_GUARD_DIR/GH-3.unattended"; printf '%s\n' "$T/third/.git" s1 > "$SDLC_GUARD_DIR/factory-GH-3.run"
for cmd in 'gh issue create --repo "$REPO" --title x' 'gh issue create --repo "${REPO}" --title x' 'gh api "repos/${REPO}/issues" -f title=x'; do
  check "denies a repo it cannot read: $cmd" 'g "$cmd" "$T/third" s1'
done
mv "$H/triage" "$T/triage"; echo /nonexistent > "$H/triage"
check "a repo that is gone denies nothing" '! g "gh issue create --title x" "$T/third" s1'
cat "$T/triage" > "$H/triage"; echo /nonexistent >> "$H/triage"
check "nor allows more elsewhere" 'g "gh issue create --title x"'
mv "$T/triage" "$H/triage"
rm "$SDLC_GUARD_DIR"/{GH-3.unattended,factory-GH-3.run}
check "denies it from another folder" 'g "gh issue create --repo org/hub --title x" "$T" s1'
printf '%s\n' "$T/hub/.git" > "$SDLC_GUARD_DIR/factory-GH-1.run"
check "allows one through the API of another repo" '! g "gh api repos/org/elsewhere/issues -f title=x"'
check "allows one in a repo without auto-triage" '! g "gh issue create --repo org/elsewhere --title x"'
for cmd in "bash $RUN triage off" "gh issue view 9" "gh issue comment 9 --body x" "gh issue list" "gh api repos/org/hub/issues" "bash /k/skills/deliver/follow-ups.sh file org/hub 9" "gh pr create --title 'gh issue create' --body x"; do
  check "allows: $cmd" '! g "$cmd"'
done
: > "$H/triage"
check "without auto-triage a run may open an issue" '! g "gh issue create --title x"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
