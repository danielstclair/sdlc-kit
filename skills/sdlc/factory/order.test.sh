#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

RUN="$(cd "$(dirname "$0")" && pwd)/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory"
export T SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$T/guard" SDLC_FACTORY_NO_OPEN=1 PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'disown "$owner"; kill "$owner" 2>/dev/null; rm -rf "$T"' EXIT

mkdir -p "$T/bin" "$T/issues"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/claude"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
n= query= filter=.
prev=
for a in "$@"; do
  case "$a" in n=*) n=${a#n=} ;; query=*) query=${a#query=} ;; esac
  [ "$prev" != --jq ] || filter=$a
  prev=$a
done
case "$*" in
  *issueOrPullRequest*)
    for n in $(grep -oE 'number: ?[0-9]+' <<<"$query" | grep -oE '[0-9]+'); do
      jq -c --arg n "$n" '{("r" + $n): {number: ($n | tonumber), state}}' "$T/issues/$n" || { echo "no issue $n" >&2; exit 1; }
    done | jq -s '{data: {repository: add}}' ;;
  *blockedBy*)
    [ ! -f "$T/offline" ] || { printf '{"data":null}gh: error connecting to api.github.com\n' >&2; exit 1; }
    jq -s --slurpfile all <(cat "$T"/issues/*) '.[0] as $i | {data: {repository: {issue: {body: $i.body, blockedBy: {nodes:
      [$i.native[] as $b | ($all[] | select(.number == $b) | {number, state, repository: {nameWithOwner: (.repo // "org/hub")}})]}}}}}' "$T/issues/$n" ;;
  "issue view"*) jq '{state, stateReason: ""}' "$T/issues/$3" | jq -r "$filter" ;;
esac
EOF
chmod +x "$T/bin/"*
issue() { jq -n --argjson n "$1" --arg s "$2" --arg b "$3" --argjson native "${4:-[]}" --arg r "${5:-org/hub}" '{number: $n, state: $s, body: $b, native: $native, repo: $r}' > "$T/issues/$1"; }

git init -q -b main "$T/hub"
git -C "$T/hub" remote add origin git@github.com:org/hub.git
git -C "$T/hub" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$T/hub/.claude" "$H"; touch "$H/watch"
echo '{"tracker":"github"}' > "$T/hub/.claude/sdlc.json"
f() { bash "$RUN" "$@"; }
claimed() { f claim --factory 2>/dev/null | cut -f1 | paste -sd' ' -; }
waiting() { jq -r --arg k "$1" '.tickets[] | select(.key == $k) | .waiting // empty' "$H/state.json"; }
queue() { rm -rf "$H/queue" "$H/runs" "$H/stage" "$H/lock"; echo on > "$H/mode"; echo "${MAX:-3}" > "$H/max"; local k; for k in "$@"; do set -- "$@" "$k@$T/hub"; shift; done; f intake "$@" >/dev/null; }
sleep 300 & owner=$!
export SDLC_FACTORY_OWNER=$owner

echo "# a ticket waits for its open blockers"
issue 1 OPEN $'## Pointers\n- Blocked by #2'
issue 2 OPEN ""
issue 3 OPEN "" '[2]'
queue GH-1 GH-2 GH-3
check "body lines and GitHub's own links both hold a ticket" '[ "$(claimed)" = GH-2 ]'
check "status names what it waits for" 'f status | grep "^GH-1 " | grep -q "waits for GH-2" && [ "$(waiting GH-3)" = "waits for GH-2" ]'
check "a waiting ticket stays queued and is no strike" '[ "$(cat "$H/stage/GH-1")" = queued ] && [ ! -f "$H/strikes" ]'
issue 2 CLOSED ""
check "it goes as soon as the blocker closes" '[ "$(claimed)" = "GH-1 GH-3" ] && [ -z "$(waiting GH-1)" ]'

echo "# what counts as a blocker"
for n in 11 12 13 14; do issue $n OPEN ""; done
issue 15 CLOSED ""
issue 16 MERGED ""
issue 20 OPEN $'**Blocked by:** #11, #12 and #13, unlike #14\nRelates to #14\nBlocked by #15\nblocked by #16'
issue 21 OPEN $'This is not blocked by #14.\nRelates to #14'
issue 22 OPEN "" '[30]'
issue 30 OPEN "" '[]' org/other
queue GH-20 GH-21 GH-22
check "prose, related and finished ones do not" '[ "$(claimed)" = GH-21 ]'
check "every open one on the line does" '[ "$(waiting GH-20)" = "waits for GH-11 (not queued), GH-12 (not queued), GH-13 (not queued)" ]'
check "one in another repo does, by its full name" '[ "$(waiting GH-22)" = "waits for org/other#30" ]'
issue 23 OPEN $'Blocked by #11 (auth, see #14), #12 (db), not blocked by #14, see also: #15'
issue 26 OPEN $'1. [ ] Blocked by #11, not #14 or #15/#16, but #12'
issue 28 OPEN $'- [ ] Blocked by #11, which is not merged yet, relates to #14 and #15; and #12'
issue 27 OPEN $'1. Blocked by #12/#13'
issue 24 OPEN $'- Blocked by #11 #12; #13'
issue 25 OPEN $'Blocked by #11, which adds the login, and #12, which stores it. It follows #14.'
queue GH-23 GH-24 GH-25 GH-26 GH-27 GH-28
check "notes, other separators and prose do not hide a later one" '[ -z "$(claimed)" ] && [ "$(waiting GH-23)" = "waits for GH-11 (not queued), GH-12 (not queued)" ] && [ "$(waiting GH-24)" = "waits for GH-11 (not queued), GH-12 (not queued), GH-13 (not queued)" ] && [ "$(waiting GH-25)$(waiting GH-26)$(waiting GH-28)" = "$(waiting GH-23)$(waiting GH-23)$(waiting GH-23)" ] && [ "$(waiting GH-27)" = "waits for GH-12 (not queued), GH-13 (not queued)" ]'
jq -nc --arg d "$T/hub" '{key: "GH-11", dir: $d, stage: "ready"}' >> "$H/history.jsonl"
claimed >/dev/null
check "a blocker whose run is archived with its PR open says so" 'grep -q "GH-11 (its PR is not merged)" <<<"$(waiting GH-23)"'
: > "$H/history.jsonl"

echo "# order"
issue 40 OPEN ""; issue 41 OPEN ""; issue 42 OPEN "Blocked by #41"
MAX=1 queue GH-40 GH-41 GH-42
check "a ticket others wait for goes first" '[ "$(claimed)" = GH-41 ]'

echo "# loops"
issue 50 OPEN "Blocked by #51"; issue 51 OPEN "Blocked by #52"; issue 52 OPEN "Blocked by #50"; issue 53 OPEN "Blocked by #50"
queue GH-50 GH-51 GH-52 GH-53
check "a loop runs nothing and is named" '[ -z "$(claimed)" ] && [ "$(waiting GH-50)" = "waits for GH-51 in a loop: remove one of the links" ]'
check "a ticket behind a loop is not in it" '[ "$(waiting GH-53)" = "waits for GH-50" ]'

echo "# GitHub does not answer"
queue GH-2 GH-40
touch "$T/offline"
check "nothing starts out of order, and status says why" '[ -z "$(claimed)" ] && waiting GH-40 | grep -q "blockers could not be read: error connecting"'
rm "$T/offline"
check "the next claim goes on" '[ "$(claimed)" = "GH-2 GH-40" ]'

echo "# runs that already started"
queue GH-40
claimed >/dev/null
printf 'SDLC-HANDOFF: {"pr":"","blockers":[{"blocker":"x","fix":"y"}]}\n' | f finish GH-40 >/dev/null
issue 40 OPEN "Blocked by #41"
f resume GH-40 >/dev/null
check "one that goes on is not held" '[ "$(claimed)" = GH-40 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
