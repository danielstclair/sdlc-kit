#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

FU="$(cd "$(dirname "$0")" && pwd)/follow-ups.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${T:?}"' EXIT
export T FU S PATH="$T/bin:$PATH"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
filter=. prev= title=
for a in "$@"; do
  [ "$prev" != --jq ] || filter=$a
  [ "$prev" != --title ] || title=$a
  prev=$a
done
case "$1 $2" in
  "pr view") [ -f "$S/pr.json" ] || exit 1; jq -r "$filter" "$S/pr.json" ;;
  "issue view") set -- "$1" "$2" "${3##*/}"; [ -f "$S/issue-$3.json" ] || exit 1; jq -r "$filter" "$S/issue-$3.json" ;;
  "issue list") jq -r "$filter" "$S/issues.json" ;;
  "issue create")
    [ "$title" != "$(cat "$S/refuse" 2>/dev/null)" ] || exit 1
    echo "$*" >> "$S/created"; cat > "$S/body"
    url="https://github.com/o/r/issues/$((100 + $(wc -l < "$S/created")))"
    jq --arg t "$title" --rawfile b "$S/body" --arg u "$url" '. + [{title: $t, body: $b, url: $u}]' "$S/issues.json" > "$S/new" && mv "$S/new" "$S/issues.json"
    echo "$url" ;;
  "pr comment"|"issue comment") echo "$*" >> "$S/comments"; cat >> "$S/comment" ;;
  "issue close") echo "$3" >> "$S/closed" ;;
esac
STUB
chmod +x "$T/bin/gh"
fresh() { S=$(mktemp -d "$T/state.XXXXXX"); echo '[]' > "$S/issues.json"; }
pr() { jq -n --arg b "$1" --argjson c "${2:-[]}" '{headRefName: $b, closingIssuesReferences: [$c[] | {number: ., url: "https://github.com/o/other/issues/\(.)"}]}' > "$S/pr.json"; }
issue() { jq -n --arg l "$2" --arg b "${3:-}" '{labels: [{name: $l}], body: $b}' > "$S/issue-$1.json"; }
plain() { fresh; pr GH-7; issue 7 bug; }
ticket() { jq -cn --arg t "$1" --argjson s "${2:-false}" '{call: "ticket", item: "src/a.ts:4 · loses the draft", why: "read it", serious: $s, title: $t, fix: "save first", check: "Given a draft, when it fails, then it is kept"}'; }
other() { jq -cn --arg c "$1" --arg i "$2" '{call: $c, item: $i, why: "because \($i)"}'; }
say() { printf 'Some words.\nFOLLOW-UPS: %s\n' "$(printf '%s\n' "$@" | jq -cs .)"; }
fu() { bash "$FU" "$@" 2>"$S/err"; }
lines() { [ "$(cat "$S/$1" 2>/dev/null | wc -l | tr -d ' ')" = "$2" ]; }

echo "# a review's leftovers"
plain
say "$(ticket "Keep the draft")" "$(other note "b.ts:1 · name")" "$(other note "c.ts:1 · factory-ready")" "$(other drop "d.ts:1 · wrong")" | fu file o/r 5 > "$S/out"
check "one small issue for the one worth doing" 'lines created 1 && grep -q -- "--title Keep the draft --label review-follow-up --body-file" $S/created'
check "it can be picked up cold" 'grep -q "^AC1 — Given a draft" $S/body && grep -q "^T1 \[AC1" $S/body && grep -q "^- Files: src/a.ts:4$" $S/body && grep -q "Raised in #5\." $S/body'
check "the rest is one comment on the PR, with reasons" 'lines comments 1 && grep -q "^pr comment 5" $S/comments && grep -q "b.ts:1 · name: because" $S/comment && grep -q "d.ts:1 · wrong: because" $S/comment'
check "it says what it did" 'grep -q "^filed https" $S/out && grep -q "^notes 2, dropped 1" $S/out'
check "it never approves a ticket for the factory" '! grep -q factory-ready $S/created'
plain; echo 'FOLLOW-UPS: []' | fu file o/r 5 >/dev/null
check "nothing left, nothing written" 'lines created 0 && lines comments 0'
for bad in "no line" "FOLLOW-UPS: [{" 'FOLLOW-UPS: [{"call":"maybe","item":"a","why":"b"}]' 'FOLLOW-UPS: [{"call":"ticket","item":"a","why":"b"}]' "FOLLOW-UPS: {}"; do
  check "refused: $bad" '! fu file o/r 5 <<<"$bad" && grep -q "nothing filed" $S/err && lines created 0 && lines comments 0'
done
say "$(ticket "Keep the draft")" | fu file o/r 5 --print > "$S/out"
check "for another tracker the ticket is printed, not opened" 'lines created 0 && grep -q "^# Keep the draft" $S/out && grep -q "^AC1" $S/out && grep -qx "Labels: review-follow-up" $S/out'
check "and the PR names it" 'grep -rqs -- "- Keep the draft" $S'
say "$(ticket Minor)" "$(ticket Loss true)" | fu file o/r 5 --print --follow-up > "$S/out"
check "and only a serious one when its own ticket was a follow-up" '! grep -q "^# Minor" $S/out && grep -q "^# Loss" $S/out && grep -q "^Labels: .*follow-up-of-follow-up" $S/out'

echo "# the project board"
mkdir -p "$T/kit/deliver" "$T/kit/sdlc" "$T/app"; cp "$FU" "$T/kit/deliver/"
printf '#!/usr/bin/env bash\necho "$*" >> "$S/board"\n[ ! -f "$S/board-says" ] || { cat "$S/board-says"; exit 0; }\necho "cannot read project" >&2; exit 1\n' > "$T/kit/sdlc/board.sh"
with_board() { bash "$T/kit/deliver/follow-ups.sh" "$@" --board "$T/app" 2>"$S/err"; }
plain; echo "GH-101 is in Todo" > "$S/board-says"
say "$(ticket One)" "$(other note "b.ts:1 · name")" | with_board file o/r 5 > "$S/out"; code=$?
check "a filed ticket goes on it" '[ $code = 0 ] && [ "$(cat $S/board)" = "$T/app add https://github.com/o/r/issues/101" ] && grep -qx "GH-101 is in Todo" $S/out'
plain; echo "no board" > "$S/board-says"
say "$(ticket One)" | with_board file o/r 5 > "$S/out"; code=$?
check "a repo without one is no news" '[ $code = 0 ] && ! grep -q board $S/out && [ ! -s $S/err ]'
plain; say "$(ticket One)" "$(ticket Two)" | with_board file o/r 5 > "$S/out"; code=$?
check "a board that fails is a note, and the tickets stand" '[ $code = 0 ] && lines created 2 && lines comments 1 && grep -q "issues/101 is filed but not on the board: cannot read project" $S/err'
fresh; issue 30 bug '- one'; echo ok > "$S/board-says"; say "$(ticket One)" | with_board split o/r 30 >/dev/null
check "so do those from an old bundle" 'lines board 1 && lines closed 1'
plain; git init -q "$T/app"; say "$(ticket One)" | SDLC_CONFIG_HOME="$T/none" fu file o/r 5 --board "$T/app" > "$S/out"; code=$?
check "the kit's own board.sh has nothing to do without a board" '[ $code = 0 ] && grep -q "^filed" $S/out && [ ! -s $S/err ]'

echo "# a rerun after a failure"
plain; echo Second > "$S/refuse"
say "$(ticket First)" "$(ticket Second)" | fu file o/r 5 >/dev/null; code=$?
check "a refused issue fails the call" '[ $code = 1 ] && lines created 1 && lines comments 0'
: > "$S/refuse"; say "$(ticket First)" "$(ticket Second)" | fu file o/r 5 >/dev/null
check "and the rerun opens only the missing one" 'lines created 2 && lines comments 1 && [ "$(grep -c "issues/10" $S/comment)" = 2 ]'

echo "# follow-ups of follow-ups"
fresh; pr GH-7; issue 7 review-follow-up
say "$(ticket Minor)" "$(ticket Loss true)" | fu file o/r 5 >/dev/null
check "only a serious one is filed, and marked" 'lines created 1 && grep -q "Loss --label review-follow-up --label follow-up-of-follow-up" $S/created && grep -q "loses the draft" $S/comment'
fresh; pr fix-it '[8]'; issue 8 review-follow-up; say "$(ticket Minor)" | fu file o/r 5 >/dev/null
check "also when only the PR's text names the ticket" 'lines created 0 && lines comments 1'
fresh; pr fix-it; say "$(ticket Minor)" | fu file o/r 5 >/dev/null
check "a PR without a ticket files as usual" 'lines created 1'
for case in "pr GH-7" :; do
  fresh; $case; say "$(ticket Minor)" | fu file o/r 5 >/dev/null; code=$?
  check "an unreadable ${case%% *} files nothing and says so" '[ $code = 1 ] && grep -q "cannot tell" $S/err && lines created 0 && lines comments 0'
done

echo "# old bundles"
fresh; issue 30 bug $'Raised in #2.\n\n- [x] fixed\n- [ ] one\n- [ ] two\n- [ ] three'
say "$(ticket One)" "$(other note two)" | fu split o/r 30 >/dev/null; code=$?
check "too few verdicts change nothing" '[ $code = 1 ] && lines created 0 && lines closed 0'
say "$(ticket One)" "$(other note two)" "$(other drop three)" | fu split o/r 30 >/dev/null
check "each item gets its verdict, then the bundle is closed" 'lines created 1 && grep -q "^issue comment 30" $S/comments && [ "$(cat $S/closed)" = 30 ]'
fresh; issue 30 bug $'- one\n- two'; echo Two > "$S/refuse"
say "$(ticket One)" "$(ticket Two)" | fu split o/r 30 >/dev/null; code=$?
check "a failed create leaves it open" '[ $code = 1 ] && lines created 1 && lines closed 0'
fresh; issue 30 bug $'1. one\n2. two'; echo 'FOLLOW-UPS: []' | fu split o/r 30 >/dev/null; code=$?
check "numbered items count too" '[ $code = 1 ] && lines closed 0'
fresh; issue 30 bug $'1. one\n   - file: x\n2. two\n   - fix: y'; say "$(ticket One)" "$(ticket Two)" | fu split o/r 30 >/dev/null
check "notes under an item are not items" 'lines closed 1'
fresh; issue 30 bug $'Left:\n  - one\n    - file: x\n  - two'; echo 'FOLLOW-UPS: []' | fu split o/r 30 >/dev/null; code=$?
check "an indented list counts as well" '[ $code = 1 ] && lines closed 0'
fresh; issue 30 bug $' 9. one\n10. two'; say "$(ticket One)" | fu split o/r 30 >/dev/null; code=$?
check "so do numbers lined up on the right" '[ $code = 1 ] && lines closed 0'
fresh; issue 30 bug $'- one\n\t- file: x\n- two\n\t- fix: y'; say "$(ticket One)" "$(ticket Two)" | fu split o/r 30 >/dev/null
check "notes indented with a tab are still notes" 'lines closed 1'
fresh; issue 30 bug 'Only prose.'; echo 'FOLLOW-UPS: []' | fu split o/r 30 >/dev/null; code=$?
check "an issue without a list is left alone" '[ $code = 1 ] && lines closed 0'
fresh; issue 30 bug $'- [x] one\n- [X] two'; echo 'FOLLOW-UPS: []' | fu split o/r 30 >/dev/null
check "one with every item ticked is closed" 'lines closed 1'
echo '[{"number":30,"title":"Follow-ups from the review of #2","labels":[]},{"number":31,"title":"Follow-ups from x","labels":[{"name":"review-follow-up"}]},{"number":32,"title":"Else","labels":[]}]' > "$S/issues.json"
check "list names the bundles only" '[ "$(fu list o/r | cut -f1)" = 30 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
