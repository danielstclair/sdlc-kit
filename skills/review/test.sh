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

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
