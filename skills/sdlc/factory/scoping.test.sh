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
n= filter=. prev=
for a in "$@"; do
  case "$a" in n=*) n=${a#n=} ;; esac
  [ "$prev" != --jq ] || filter=$a
  prev=$a
done
case "$*" in
  *issueOrPullRequest*) echo '{"data":{"repository":{"r1":{"number":9,"state":"'"$(cat "$T/blocker")"'"}}}}' ;;
  *blockedBy*) jq -n --rawfile b "$T/issues/$n" '{data: {repository: {issue: {body: $b, blockedBy: {nodes: []}}}}}' ;;
  "issue view"*body*) [ ! -f "$T/unreadable" ] || { echo "HTTP 502" >&2; exit 1; }; cat "$T/issues/$3" ;;
  "issue edit"*) echo "$3" >> "$T/edits"; cat > "$T/new" && mv "$T/new" "$T/issues/$3"; [ ! -f "$T/cancel" ] || bash "$RUN" cancel "GH-$3" >/dev/null ;;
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
settled() { printf '# Ticket\n%s\n\n# Brief: %s\ndo it\nSCOPE: %s\n' "$2" "$1" "$GOOD" | f scope "$1@$T/hub" 2>"$T/err"; }
take() { echo "$2" > "$T/issues/${1#GH-}"; f intake "$1@$T/hub" >/dev/null; f claim --factory >/dev/null; }
next() { f claim --factory 2>/dev/null | grep "^$1	" | cut -f3-; }
stage() { cat "$H/stage/$1"; }
body() { cat "$T/issues/$1"; }
striking() { grep -qx "$1" "$H/strikes" 2>/dev/null; }
drop() { f cancel "$1" >/dev/null; }

echo "# an unclear ticket gets a deeper look"
take GH-1 "Make it nicer."
out=$(scope GH-1 "$ASK")
notes=$(cut -f2 <<<"$out")
check "the first look asks for it instead of stopping" 'grep -q "^GH-1 deep	" <<<"$out" && [ "$(stage GH-1)" = preflight ] && [ -f $T/guard/GH-1.unattended ] && ! striking GH-1'
check "its notes hold the questions and name the ticket format" 'grep -q "Which color" "$notes" && [ -f "$(sed -n "s/^Ticket format: //p" "$notes")" ]'
kill "$owner"; wait "$owner" 2>/dev/null; sleep 300 & owner=$!; disown "$owner"; export SDLC_FACTORY_OWNER=$owner
check "a session that died in between does it again" '[ "$(next GH-1 | cut -f1)" = deep ]'
out=$(settled GH-1 "Make the button blue.")
check "settled, the cook starts" 'grep -q "^GH-1 good: cook opus	" <<<"$out"'
check "the ticket is added below the user's own text" '[ "$(body 1 | head -1)" = "Make it nicer." ] && body 1 | grep -qx "Make the button blue."'

echo "# writing it again"
again() { drop "$1"; f retry "$1" >/dev/null; rm -f "$H/scope/$1".*; f claim --factory >/dev/null; scope "$1" "$ASK" >/dev/null; settled "$1" "$2" >/dev/null; }
again GH-1 "Make the button green."
check "a later pass replaces its own section" 'body 1 | grep -q green && ! body 1 | grep -q blue && [ "$(body 1 | grep -c "Make it nicer")" = 1 ]'
sed -i.bak 's/^Make the button green.$/& And round./' "$T/issues/1"
again GH-1 "Make the button red."
check "but never one the user edited" 'body 1 | grep -q "green. And round" && body 1 | grep -q "button red" && [ "$(body 1 | grep -c "sdlc-factory: scoped")" = 1 ]'
before=$(body 1); touch "$T/unreadable"
again GH-1 "Make the button black."
check "an issue that cannot be read is not written" '[ "$(body 1)" = "$before" ] && [ "$(stage GH-1)" = preflight ]'
rm "$T/unreadable"
echo '{"permissions":{"deny":["Bash(gh issue edit:*)"]}}' > "$T/hub/.claude/settings.json"
again GH-1 "Make the button black."
check "nor against a rule of the repo" '[ "$(body 1)" = "$before" ]'
rm "$T/hub/.claude/settings.json"; drop GH-1

echo "# what only the user can answer"
take GH-2 "Do it."; scope GH-2 "$ASK" >/dev/null
f send GH-2 "release it when done" >/dev/null
scope GH-2 "$ASK" >/dev/null
check "ends as a question, without a strike" '[ "$(stage GH-2)" = needs-you ] && ! striking GH-2 && jq -r ".blockers[0].fix" $H/runs/GH-2.json | grep -q "Which color.*sdlc tell GH-2"'
check "a message nobody read yet is still waiting" 'grep -q "release it when done" $H/inbox/GH-2/*.new'
f resume GH-2 >/dev/null
check "and counts, as no scoper saw it" '[ "$(next GH-2 | cut -f1)" = deep ]'
scope GH-2 "$ASK" >/dev/null
check "the chef cannot answer it" 'grep -q "only the user" <<<"$(f resume GH-2 "blue")" && [ "$(stage GH-2)" = needs-you ]'
f send GH-2 "green please" >/dev/null; f resume GH-2 >/dev/null
out=$(next GH-2)
check "the user's answer goes to the scoper, not to a cook" '[ "$(cut -f1 <<<"$out")" = deep ] && grep -q "user: green please" "$(cut -f2 <<<"$out")"'
settled GH-2 "Make it green." >/dev/null; drop GH-2
take GH-3 "x"; scope GH-3 nonsense >/dev/null; scope GH-3 nonsense >/dev/null
check "a scoper that gives no verdict twice does count" '[ "$(stage GH-3)" = needs-you ] && striking GH-3'
take GH-4 "x"; scope GH-4 "$ASK" >/dev/null
printf '# Brief: x\nSCOPE: %s\n' "$GOOD" | f scope "GH-4@$T/hub" >/dev/null
check "so does one that settles it without writing the ticket" '[ "$(stage GH-4)" = needs-you ] && striking GH-4'

echo "# it has to wait"
take GH-5 "x"; scope GH-5 "$ASK" >/dev/null
out=$(settled GH-5 "Later. 
Blocked by #9")
check "a blocker the deep pass found holds it" '[ "$out" = "GH-5 good, but it waits for GH-9" ] && [ "$(stage GH-5)" = queued ] && [ ! -e $T/guard/GH-5.unattended ] && [ -z "$(next GH-5)" ]'
echo CLOSED > "$T/blocker"
check "until that one is closed" '[ "$(next GH-5 | cut -f1)" = "cook opus" ]'

echo OPEN > "$T/blocker"; f clear >/dev/null; f cancel GH-5 >/dev/null
echo '{"permissions":{"deny":["Bash(gh issue edit * --body*)"]}}' > "$T/hub/.claude/settings.json"
take GH-7 "x"; scope GH-7 "$ASK" >/dev/null
check "also when the ticket cannot be written, and without a strike" 'settled GH-7 "Blocked by #9" >/dev/null; [ "$(stage GH-7)" = needs-you ] && grep -q "Blocked by #9" $H/runs/GH-7.json && ! striking GH-7 && [ "$(body 7)" = x ]'
f resume GH-7 "go on" >/dev/null; jq '.at -= 400000' "$H"/scope/GH-7.*.json > "$T/v"; cp "$T/v" "$(ls "$H"/scope/GH-7.*.json)"; f send GH-7 "9 is done" >/dev/null; f resume GH-7 >/dev/null; out=$(next GH-7)
check "sent on by the user, its cook gets the brief" '[ "$(cut -f1 <<<"$out")" = "resume opus" ] && brief=$(sed -n "s/^Brief: //p" "$(cut -f2 <<<"$out")") && grep -q "do it" "$brief"'
drop GH-7; echo CLOSED > "$T/blocker"; take GH-14 "x"; scope GH-14 "$ASK" >/dev/null
check "a blocker that is closed does not stop it" 'grep -q "good: cook" <<<"$(settled GH-14 "Blocked by #9")"'
drop GH-14; echo OPEN > "$T/blocker"
touch "$H/away"; mkdir -p "$T/kit/guards"; echo strict > "$T/kit/guards/profile"
echo '{"permissions":{"ask":["Bash(gh issue edit:*)"]}}' > "$T/hub/.claude/settings.json"
take GH-8 "x"; scope GH-8 "$ASK" >/dev/null; settled GH-8 "y" >/dev/null
check "under strict guards a rule that asks counts as a no" '[ "$(body 8)" = x ] && [ "$(stage GH-8)" = preflight ]'
rm "$T/kit/guards/profile"; drop GH-8; take GH-15 "x"; scope GH-15 "$ASK" >/dev/null; settled GH-15 "y" >/dev/null
check "in away mode with relaxed guards it does not" 'body 15 | grep -qx y'
rm "$H/away"; drop GH-15; take GH-16 "x"; scope GH-16 "$ASK" >/dev/null; settled GH-16 "y" >/dev/null
check "attended it does" '[ "$(body 16)" = x ]'
rm "$T/hub/.claude/settings.json"; drop GH-16
take GH-17 "x"; scope GH-17 "$ASK" >/dev/null; settled GH-17 "Blocked by org/other#9" >/dev/null
check "a blocker the order cannot read is left to the user" '[ "$(stage GH-17)" = needs-you ]'
drop GH-17; echo CLOSED > "$T/blocker"
for line in "Blocked by https://github.com/org/other/issues/9" "Blocked by #9, org/other#10" "Blocked by issue #9" "Blocked by [#9](https://github.com/org/hub/issues/9)" "Blocked by [login](https://github.com/org/other/issues/9)" "Blocked by the login work" $'Blocked by:\n- #9' $'## Blocked by\n- #9' "1. Blocked by #9" "- [x] Blocked by #9" "Blocked by: none except #9" "Blocked by #9 and#10" "Blocked by org/x#9, blocked by #9"; do
  take GH-19 "x"; scope GH-19 "$ASK" >/dev/null; settled GH-19 "$line" >/dev/null
  check "also: ${line//$'\n'/ }" '[ "$(stage GH-19)" = needs-you ]'
  drop GH-19; f clear >/dev/null; rm -f "$H"/scope/GH-19.* "$H/history.jsonl"; touch "$H/history.jsonl"
done
take GH-19 "x"; scope GH-19 "$ASK" >/dev/null
check "but not a line that says none" 'grep -q "good: cook" <<<"$(settled GH-19 "Blocked by: none, see docs/2024-plan.md")"'
drop GH-19; take GH-20 "x"; scope GH-20 "$ASK" >/dev/null
check "nor several closed ones" 'grep -q "good: cook" <<<"$(settled GH-20 "- **Blocked by:** #9, #10 and #11")"'
drop GH-20
drop GH-19; echo OPEN > "$T/blocker"
f intake "PROJ-1@$T/hub" >/dev/null; f claim --factory >/dev/null; scope PROJ-1 "$ASK" >/dev/null; settled PROJ-1 "Blocked by WEB2-9" >/dev/null
check "so is one on another tracker" '[ "$(stage PROJ-1)" = needs-you ] && ! striking PROJ-1 && grep -q "Blocked by WEB2-9" $H/runs/PROJ-1.json'
f retry PROJ-1 >/dev/null
check "and a retry runs it" 'next PROJ-1 | grep -q "^cook opus	/"'
drop PROJ-1
take GH-10 "x"; f off now >/dev/null; f retry GH-10 >/dev/null; f claim >/dev/null; scope GH-10 "$ASK" >/dev/null; settled GH-10 "Blocked by #9" >/dev/null
check "one retried while the factory is off waits for the user" '[ "$(stage GH-10)" = needs-you ] && [ -z "$(f claim)" ]'
echo on > "$H/mode"; drop GH-10

echo "# nothing gets lost"
take GH-11 "my own text"; scope GH-11 "$ASK" >/dev/null; mkdir -p "$H/resume/GH-11.section"; settled GH-11 "y" >/dev/null
check "text that cannot be set apart is not overwritten" '[ "$(body 11)" = "my own text" ]'
rmdir "$H/resume/GH-11.section"; again GH-11 "Do red."
sed -i.bak 's/^<!-- sdlc-factory: scoped .*/<!-- sdlc-factory: scoped -->/; s/^Do red.$/Do blue./' "$T/issues/11"; again GH-11 "Do green."
check "nor an edit when the mark lost its checksum" 'body 11 | grep -qx "Do blue." && body 11 | grep -qx "Do green."'
printf 'mine\n<!-- sdlc-factory: scoped 1 -->\nA edited\n<!-- sdlc-factory: end -->\n<!-- sdlc-factory: scoped 2 -->\nB edited\n<!-- sdlc-factory: end -->\n' > "$T/issues/11"
again GH-11 "Do one."; again GH-11 "Do two."
check "nor the edits in a copied section" 'body 11 | grep -qx "A edited" && body 11 | grep -qx "B edited" && body 11 | grep -qx "Do two." && ! body 11 | grep -qx "Do one."'
drop GH-11; take GH-18 "x"; scope GH-18 "$ASK" >/dev/null; drop GH-18
check "one cancelled during the deeper look is still unclear" 'grep -q "only the user" <<<"$(f resume GH-18 "go")"'
f send GH-18 blue >/dev/null; f resume GH-18 >/dev/null
check "and goes back to it" '[ "$(next GH-18 | cut -f1)" = deep ]'
drop GH-18; take GH-12 "x"; scope GH-12 "$ASK" >/dev/null; touch "$T/cancel"
check "a run cancelled while its ticket is written gets no cook" '! grep -q "good: cook" <<<"$(settled GH-12 "Blocked by #9")" && [ "$(stage GH-12)" = cancelled ]'
rm "$T/cancel"
take GH-13 "x"; printf '# Brief: x\nSCOPE: %s\n' "$GOOD" | f scope "GH-13@$T/hub" >/dev/null
echo 'SDLC-HANDOFF: {"pr":"","blockers":[{"blocker":"needs a token","fix":"set it"}]}' | f finish GH-13 >/dev/null
scope GH-13 "$ASK" >/dev/null; f resume GH-13 "try again" >/dev/null
check "a later pick does not send a cook's run back to scoping" '[ "$(next GH-13 | cut -f1)" = "resume opus" ]'

echo "# not asked by the factory"
echo "x" > "$T/issues/6"; : > "$T/edits"
check "pick gets the plain verdict and nothing is written" 'grep -q "^GH-6 detail: " <<<"$(scope GH-6 "$ASK")" && grep -q "^GH-6 good, not claimed" <<<"$(settled GH-6 "y")" && [ ! -s "$T/edits" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
