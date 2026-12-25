#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/pending-review.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export PATH="$T/bin:$PATH" GH_LOG="$T/posted.json" GH_PENDING="$T/pending.json"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
jqarg() { while [ $# -gt 0 ]; do [ "$1" = --jq ] && { echo "$2"; return; }; shift; done; echo .; }
case "$1 $2" in
  "api user") echo me ;;
  "pr view") echo abc123 ;;
  "pr diff") cat <<'DIFF'
diff --git a/src/a.js b/src/a.js
index 1..2 100644
--- a/src/a.js
+++ b/src/a.js
@@ -10,3 +10,4 @@ fn
 keep
-old
+new
+++ added starting with pluses
 tail
diff --git a/docs/my file.md b/docs/my file.md
--- a/docs/my file.md	
+++ b/docs/my file.md	
@@ -1,1 +1,2 @@
 a
+b
diff --git "a/docs/q\"uote.md" "b/docs/q\"uote.md"
--- "a/docs/q\"uote.md"
+++ "b/docs/q\"uote.md"
@@ -1,1 +1,2 @@
 a
+b
DIFF
  ;;
  *)
    if [[ "$*" == *"--method POST"* ]]; then
      [ -n "${GH_FAIL_POST:-}" ] && { echo "HTTP 422: Unprocessable Entity" >&2; exit 1; }
      cat > "$GH_LOG"; echo https://github.com/o/r/pull/1#pullrequestreview-9
    else
      [ -n "${GH_FAIL_REVIEWS:-}" ] && { echo "HTTP 401: Bad credentials" >&2; exit 1; }
      jq -r "$(jqarg "$@")" "$GH_PENDING"
    fi ;;
esac
STUB
chmod +x "$T/bin/gh"

echo '[]' > "$GH_PENDING"
out=$(echo '[{"path":"src/a.js","line":11,"body":"[correctness] bad — fix"},
  {"path":"src/a.js","line":12,"body":"[spec] plus line — keep"},
  {"path":"src/a.js","line":40,"body":"[standards] far away — move"}]' | bash "$SCRIPT" o/r 1)
check "posts a pending review: no event, pinned to head" '[ "$(jq -r ".event // \"none\"" $GH_LOG)" = none ] && [ "$(jq -r .commit_id $GH_LOG)" = abc123 ]'
check "lines inside hunks go inline on the new side" '[ "$(jq -c "[.comments[] | [.line, .side]]" $GH_LOG)" = "[[11,\"RIGHT\"],[12,\"RIGHT\"]]" ]'
rm -f "$GH_LOG"
echo '[{"path":"docs/my file.md","line":2,"body":"x"}]' | bash "$SCRIPT" o/r 1 >/dev/null
check "a path with a space (git adds a tab) still goes inline" '[ "$(jq ".comments | length" $GH_LOG)" = 1 ]'
rm -f "$GH_LOG"
echo '[{"path":"docs/q\"uote.md","line":2,"body":"x"}]' | bash "$SCRIPT" o/r 1 >/dev/null
check "a quoted path is unquoted" '[ "$(jq -r ".comments[0].path // empty" $GH_LOG)" = "docs/q\"uote.md" ]'
rm -f "$GH_LOG"
echo '[{"path":"src/a.js","line":11,"body":"[correctness] bad — fix"},
  {"path":"src/a.js","line":12,"body":"[spec] plus line — keep"},
  {"path":"src/a.js","line":40,"body":"[standards] far away — move"}]' | bash "$SCRIPT" o/r 1 >/dev/null
check "lines outside the diff go in the body" 'jq -r .body $GH_LOG | grep -q "src/a.js:40" && ! jq -r .body $GH_LOG | grep -q "src/a.js:11"'
check "reports counts and the review URL" 'grep -q "^pending review: 2 inline, 1 in body · https://github.com/o/r/pull/1#pullrequestreview-9 · read every comment" <<<"$out"'

rm -f "$GH_LOG"
out=$(echo '[]' | bash "$SCRIPT" o/r 1); code=$?
check "no findings → nothing posted, exit 0" '[ $code = 0 ] && [ "$out" = "nothing to comment" ] && [ ! -f $GH_LOG ]'
out=$(GH_FAIL_POST=1 bash "$SCRIPT" o/r 1 <<<'[{"path":"src/a.js","line":11,"body":"x"}]' 2>&1); code=$?
check "a failed POST is not reported as already pending" '[ $code != 0 ] && [ $code != 3 ] && grep -q "HTTP 422" <<<"$out"'
out=$(GH_FAIL_REVIEWS=1 bash "$SCRIPT" o/r 1 <<<'[{"path":"src/a.js","line":11,"body":"x"}]' 2>&1); code=$?
check "a failed pending-review lookup stops with its error, nothing posted" '[ $code != 0 ] && [ $code != 3 ] && grep -q "HTTP 401" <<<"$out" && [ ! -f $GH_LOG ]'
out=$(bash "$SCRIPT" </dev/null 2>&1); code=$?
check "missing arguments print usage, not exit 3" '[ $code != 3 ] && grep -q "usage: pending-review.sh" <<<"$out"'

rm -f "$GH_LOG"
echo '[{"state":"PENDING","user":{"login":"me"},"html_url":"https://github.com/o/r/pull/1#pullrequestreview-5"}]' > "$GH_PENDING"
out=$(echo '[{"path":"src/a.js","line":11,"body":"x"}]' | bash "$SCRIPT" o/r 1); code=$?
check "an existing pending review of yours → exit 3, nothing posted" '[ $code = 3 ] && [ ! -f $GH_LOG ] && grep -q "pullrequestreview-5" <<<"$out"'

echo "# reviewed.sh"
RV="$(cd "$(dirname "$0")" && pwd)/reviewed.sh"
export RV SDLC_KIT_HOME="$T/kit"
check "check without a marker → none, exit 1" 'out=$(bash $RV check o/r 15 h1); [ $? = 1 ] && [ "$out" = none ]'
check "mark writes head, base, level, date" 'bash $RV mark o/r 15 deep h1 mb1 >/dev/null && jq -e ".head == \"h1\" and .base == \"mb1\" and .level == \"deep\" and (.at | test(\"^20\"))" $SDLC_KIT_HOME/reviewed/o_r_15 >/dev/null'
check "same head → level, exit 0" 'bash $RV check o/r 15 h1 | grep -q "^deep "'
check "same head and merge base → exit 0" 'bash $RV check o/r 15 h1 mb1 >/dev/null'
check "new head → stale, exit 1" 'out=$(bash $RV check o/r 15 h2); [ $? = 1 ] && grep -q "^stale: reviewed h1" <<<"$out"'
check "other merge base → stale (whole range)" 'out=$(bash $RV check o/r 15 h1 mb2); [ $? = 1 ] && grep -q "whole range" <<<"$out"'
check "mark refuses an unknown level" '! bash $RV mark o/r 15 thorough h1 mb1 2>/dev/null'
check "other PR has its own marker" '[ "$(bash $RV check o/r 16 h1)" = none ]'
mkdir -p "$T/rvbin"
cat > "$T/rvbin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr view"*) echo "${RV_HEAD:-h1}" ;;
  "pr diff"*) printf 'diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-%s\n+%s\n' old "${RV_CHANGE:-new}" ;;
esac
STUB
chmod +x "$T/rvbin/gh"
export RVP="$T/rvbin:$PATH"
check "mark on the current head stores the patch-id and high count" 'PATH=$RVP bash $RV mark o/r 20 standard h1 mb1 2 >/dev/null && jq -e ".patch | test(\"^[0-9a-f]{40}$\")" $SDLC_KIT_HOME/reviewed/o_r_20 >/dev/null && bash $RV check o/r 20 h1 | grep -q "high:2$"'
check "rebased head with the same change keeps the review" 'p=$(PATH=$RVP bash $RV patch o/r 20); bash $RV check o/r 20 h9 mb9 "$p" >/dev/null'
check "rebased head with a different change is stale" 'p=$(RV_CHANGE=other PATH=$RVP bash $RV patch o/r 20); out=$(bash $RV check o/r 20 h9 mb9 "$p"); [ $? = 1 ] && grep -q "change differs" <<<"$out"'
check "a whitespace-only change after the review is stale" 'p=$(RV_CHANGE="  new" PATH=$RVP bash $RV patch o/r 20); bash $RV check o/r 20 h9 mb9 "$p" >/dev/null; [ $? = 1 ]'
check "mark on a head that is not the PR's current one stores no patch-id" 'RV_HEAD=h5 PATH=$RVP bash $RV mark o/r 21 quick h1 mb1 >/dev/null && jq -e ".patch == null and .high == 0" $SDLC_KIT_HOME/reviewed/o_r_21 >/dev/null && ! bash $RV check o/r 21 h9 "" "" >/dev/null'
check "mark refuses a non-numeric high count" '! PATH=$RVP bash $RV mark o/r 22 quick h1 mb1 lots 2>/dev/null'

echo "# reviewed.sh since"
R="$T/pr"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
put() { printf '%s\n' "$2" > "$R/$1"; g add -A; g commit -qm "$1"; g rev-parse HEAD; }
since() { bash $RV since o/r "$1" "$2" "$3" "${4:-standard}" "$R"; }
marked() { PATH=$RVP bash $RV mark o/r "$@" >/dev/null; }
changed() { g diff --name-only "$(jq -r .tree <<<"$1")" "$2" | tr '\n' ' '; }
git init -q -b main "$R"
base=$(put shared base)
g checkout -q -b pr
reviewed=$(put feature reviewed)
marked 30 deep "$reviewed" "$base" - <<<'[{"file":"feature","line":1,"severity":"high","issue":"it'"'"'s wrong"}]'
fixed=$(put fix fixed)
check "mark - counts and stores the open highs" 'bash $RV check o/r 30 $reviewed | grep -q "high:1$" && jq -e ".highs == [{file: \"feature\", line: 1, issue: \"it'"'"'s wrong\"}]" $SDLC_KIT_HOME/reviewed/o_r_30 >/dev/null'
check "since covers only the fix commits" 'out=$(since 30 $fixed $base) && [ "$(changed "$out" $fixed)" = "fix " ]'
check "since carries the earlier highs over" '[ "$(since 30 $fixed $base | jq -r ".highs[].issue")" = "it'"'"'s wrong" ]'
check "since alone does not satisfy check" '! bash $RV check o/r 30 $fixed $base >/dev/null'
check "since at a higher level than the earlier review → full" 'marked 31 quick $reviewed $base; out=$(since 31 $fixed $base); [ $? = 1 ] && [ "$out" = "full: the earlier review was only quick" ]'
check "since without a marker → full" 'out=$(since 32 $fixed $base); [ $? = 1 ] && [ "$out" = "full: no earlier review recorded" ]'
check "since on the reviewed head → full" 'out=$(since 30 $reviewed $base); [ $? = 1 ] && grep -q "^full: no commits since" <<<"$out"'
check "since with a high count but no list → full" 'marked 33 deep $reviewed $base 2; out=$(since 33 $fixed $base); [ $? = 1 ] && grep -q "left 2 high" <<<"$out"'
g checkout -q main
newbase=$(put upstream other)
g checkout -q pr
g merge -q --no-edit main
merged=$(g rev-parse HEAD)
check "a base merge stays out of the diff" 'out=$(since 30 $merged $newbase) && [ "$(changed "$out" $merged)" = "fix " ]'
printf 'slipped in\n' >> "$R/upstream"
g commit -qa --amend --no-edit
sneaky=$(g rev-parse HEAD)
check "an edit hidden in the merge commit is in the diff" 'out=$(since 30 $sneaky $newbase) && [ "$(changed "$out" $sneaky)" = "fix upstream " ]'
g checkout -q main
conflicting=$(put feature theirs)
g checkout -q pr
g merge -q --no-edit main >/dev/null 2>&1
resolved=$(put feature resolved)
check "a conflict resolution is in the diff" 'out=$(since 30 $resolved $conflicting) && changed "$out" $resolved | grep -q "^feature "'
marked 34 deep "$fixed" "$reviewed"
later=$(g rev-parse HEAD)
check "a merge base older than the reviewed one → full" 'out=$(since 34 $later $base); [ $? = 1 ] && grep -q "^full: the merge base moved" <<<"$out"'
g checkout -q -b rebased "$base"
rebased=$(put feature rewritten)
check "a rebased head → full" 'out=$(since 30 $rebased $base); [ $? = 1 ] && grep -q "not an ancestor" <<<"$out"'
check "marking the re-reviewed head satisfies check, open highs kept" 'marked 30 standard $fixed $base - <<<"[{\"issue\":\"still wrong\"}]" && bash $RV check o/r 30 $fixed $base | grep -q "^standard .* high:1$"'
check "mark refuses malformed highs and keeps the old marker" '! marked 30 deep $fixed $base - <<<"[{\"file\":\"a\"}]" 2>/dev/null && ! marked 30 deep $fixed $base - </dev/null 2>/dev/null && bash $RV check o/r 30 $fixed | grep -q "^standard .* high:1$"'

echo "# reviewed.sh when only the surroundings changed"
N="$T/near"
n() { git -C "$N" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
mkdir -p "$T/nearbin"
cat > "$T/nearbin/gh" <<'STUB'
#!/usr/bin/env bash
range=${2##*/}
case "$*" in
  *"/compare/"*--jq*) echo "$(git -C "$N" merge-base "${range%...*}" "${range#*...}") ${ALL_FILES:-true}" ;;
  *"/compare/"*diff) git -C "$N" diff "$range" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$T/nearbin/gh"
export N
near() { PATH="$T/nearbin:$PATH" bash $RV "$@"; }
save() { n add -A; n commit -qm x; }
edit() { sed "$2" "$N/$1" > "$T/edited" && cat "$T/edited" > "$N/$1"; }
insert() { awk -v after="$2" -v text="$3" '{ print } $0 == after { print text }' "$N/$1" > "$T/edited" && cat "$T/edited" > "$N/$1"; }
main_does() { n checkout -q -B base "$near_base"; "$@"; save; }
pr_again() { n checkout -q -B again base; n checkout -q "$near_head" -- new.txt renamed run.sh pic; n rm -q --cached old; rm "$N/old"; edit code 's/^line 20$/changed 20/'; insert code 'line 30' 'added after 30'; }
still() { save; near check o/r 50 "$(n rev-parse HEAD)" "$(n merge-base base HEAD)" >/dev/null; }
git init -q -b base "$N"
seq 1 60 | sed 's/^/line /' > "$N/code"; seq 1 20 > "$N/old"; echo run > "$N/run.sh"; printf 'a\0b' > "$N/pic"; echo o > "$N/other"; save
near_base=$(n rev-parse HEAD)
n checkout -q -b first
n mv old renamed; echo new > "$N/new.txt"; chmod +x "$N/run.sh"; printf 'a\0c' > "$N/pic"; edit code 's/^line 20$/changed 20/'; insert code 'line 30' 'added after 30'; save
near_head=$(n rev-parse HEAD)
near mark o/r 50 deep "$near_head" "$near_base" >/dev/null
for case in "edit code s/^line.19$/theirs/" "edit code /^line.21$/d" "edit code /^line.31$/d" "edit code s/^line.17$/a&b/" "edit code 1,5d" "edit other s/o/p/"; do
  # shellcheck disable=SC2086
  main_does $case
  check "the base did: $case → the review stays" 'pr_again; still'
done
main_does insert code 'line 18' theirs
check "and when it only adds a line above" 'pr_again; still'
n checkout -q -B again "$near_head"; n merge -q --no-edit base >/dev/null
check "so does a merge of the base" 'near check o/r 50 "$(n rev-parse HEAD)" "$(n rev-parse base)" | grep -q "^deep .* high:0$"'
check "but not when GitHub cannot list every file" '! ALL_FILES=false near check o/r 50 "$(n rev-parse HEAD)" "$(n rev-parse base)" >/dev/null'
check "nor when the merge base is not named" '! near check o/r 50 "$(n rev-parse HEAD)" >/dev/null'
expires() { local what=$1; shift; pr_again; "$@"; check "$what expires it" '! still'; }
expires "another added line" insert code 'line 40' more
expires "a changed added line" edit code 's/added after 30/added after  30/'
expires "a removed line put back" edit code 's/^changed 20$/line 20/'
expires "another removed line" edit code '/^line 50$/d'
expires "a change to one more file" edit other 's/o/q/'
swap_file() { edit code '/^added after 30$/d'; insert other o 'added after 30'; }
expires "the same line in another file" swap_file
expires "a lost mode change" chmod -x "$N/run.sh"
expires "a new mode change" chmod +x "$N/other"
expires "another new name" mv "$N/renamed" "$N/renamed2"
binary() { printf 'a\0d' > "$N/pic"; }
expires "other binary content" binary
newline() { printf new > "$N/new.txt"; }
expires "a lost newline at the end of a file" newline
move() { edit code '/^added after 30$/d'; insert code "line $1" 'added after 30'; }
expires "the same line further down" move 45
expires "the same line one line up" move 29
main_does insert code 'line 30' theirs
pr_again
check "a line the base added at the same spot expires it" '! still'
main_does edit code 's/^line 20$/theirs/'
pr_again; edit code 's/^theirs$/changed 20/'
check "a line the base changed itself expires it" '! still'

echo "# reviewed.sh skip"
bash "$(dirname "$RV")/../guards/guards.sh" on review >/dev/null
cat > "$T/rvbin/gate-gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr view"*) echo "{\"number\":40,\"url\":\"https://github.com/o/r/pull/40\",\"headRefOid\":\"$GATE_HEAD\",\"baseRefName\":\"main\"}" ;;
  "pr diff"*) echo ;;
esac
STUB
mkdir -p "$T/gatebin" && mv "$T/rvbin/gate-gh" "$T/gatebin/gh" && chmod +x "$T/gatebin/gh"
gate() { jq -cn --arg d "$T" '{tool_name:"Bash",tool_input:{command:"gh pr merge 40 --repo o/r"},cwd:$d}' | GATE_HEAD=$1 PATH="$T/gatebin:$PATH" bash "$(dirname "$RV")/../sdlc/merge-gate.sh"; }
skip() { bash $RV skip o/r "$@" >/dev/null; }
check "gate blocks without a review or a skip" 'gate $fixed | grep -q "\"deny\""'
check "skip is accepted at that head and says not reviewed" 'skip 40 $fixed && bash $RV check o/r 40 $fixed $base | grep -q "^skipped .* not reviewed, user.s choice, high:0$"'
check "gate passes with the skip" '[ -z "$(gate $fixed)" ]'
check "a new push refuses the skip" '[ "$(bash $RV check o/r 40 $merged)" = none ] && gate $merged | grep -q "\"deny\""'
check "skip on another PR does not count" '[ "$(bash $RV check o/r 41 $fixed)" = none ]'
check "since ignores a skip" 'out=$(since 40 $fixed $base); [ $? = 1 ] && [ "$out" = "full: no earlier review recorded" ]'
marked 40 deep "$reviewed" "$base" - <<<'[{"issue":"still open"}]'
check "a review recorded after a skip drops it" '! bash $RV check o/r 40 $fixed $base >/dev/null'
check "a skip over a review with open highs passes and keeps them" 'skip 40 $fixed && [ -z "$(gate $fixed)" ] && [ "$(since 40 $fixed $base | jq -r ".highs[].issue")" = "still open" ] && [ "$(since 40 $fixed $base | jq -r .from)" = $reviewed ]'
check "a skip passes open highs at the reviewed head itself" 'gate $reviewed | grep -q "high-severity" && skip 40 $reviewed && [ -z "$(gate $reviewed)" ]'
check "a clean review of the head wins over a skip" 'marked 42 deep $fixed $base && skip 42 $fixed && bash $RV check o/r 42 $fixed | grep -q "^deep "'
check "skip without a head prints usage" '! bash $RV skip o/r 43 2>/dev/null'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
