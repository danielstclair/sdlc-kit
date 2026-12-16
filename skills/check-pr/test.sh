#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

CI="$(cd "$(dirname "$0")" && pwd)/ci.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export SDLC_KIT_HOME="$T/kit" CI_RUN_ID_POLL=0 PATH="$T/bin:$PATH"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'EOF'
#!/bin/sh
[ -f "${GH_CHECKS:-}" ] || exit 0
[ -n "${GH_PR_CHECKS_ERROR:-}" ] && [ "$1 $2" = "pr checks" ] && { echo "$GH_PR_CHECKS_ERROR" >&2; exit 1; }
case "$1 $2 $*" in
  "api repos/"*check-runs*) jq length "$GH_CHECKS" ;;
  "api repos/"*) echo 0 ;;
  *--watch*) ;;
  "pr checks"*) jq -r "$(echo "$@" | sed 's/.*--jq //')" "$GH_CHECKS" ;;
esac
exit 0
EOF
chmod +x "$T/bin/gh"

echo "# ci.sh wait / failed"
check "usage on missing args" 'bash $CI wait org/a 9 2>&1 | grep -q usage; [ "${PIPESTATUS[0]}" = 2 ]'
check "usage on unknown subcommand" '! bash $CI nope org/a 9 2>/dev/null'
export GH_CHECKS="$T/checks.json"
echo '[]' > "$GH_CHECKS"
check "no checks registered → none" '[ "$(bash $CI wait org/a 9 bbb)" = none ]'
echo '[{"name":"lint","bucket":"pass","link":"x","workflow":"w"},{"name":"e2e","bucket":"skipping","link":"x","workflow":"w"}]' > "$GH_CHECKS"
check "pass and skipping → pass" '[ "$(bash $CI wait org/a 9 bbb)" = pass ]'
echo '[{"name":"lint","bucket":"pass","link":"x","workflow":"w"},{"name":"ci/circleci","bucket":"cancel","link":"https://circleci.com/x","workflow":""},{"name":"test","bucket":"fail","link":"https://github.com/org/a/actions/runs/42/job/7","workflow":"PR"}]' > "$GH_CHECKS"
check "fail or cancel → fail" '[ "$(bash $CI wait org/a 9 bbb)" = fail ]'
check "failed lists failing checks with Actions run id" '[ "$(bash $CI failed org/a 9 | jq -sc "map(.runId)")" = "[null,\"42\"]" ]'
check "wait gives up after CI_GH_MAX_ERRORS gh errors" 'out=$(GH_PR_CHECKS_ERROR="HTTP 502" CI_GH_MAX_ERRORS=3 bash $CI wait org/a 9 bbb 2>&1); [ $? = 1 ] && grep -qx fail <<<"$out" && grep -q "failed 3 times: HTTP 502" <<<"$out"'
unset GH_CHECKS

echo "# ci.sh sig"
d1='{"fixable":[{"check":"test","kind":"test","errors":["src/a.ts:12:4 expected 3 got 4","more"]},{"check":"lint","kind":"lint","errors":["no-unused-vars at line 7"]}],"reportable":[]}'
d2='{"fixable":[{"check":"lint","kind":"lint","errors":["no-unused-vars at line 19"]},{"check":"test","kind":"test","errors":["src/a.ts:80:1 expected 5 got 6"]}]}'
d3='{"fixable":[{"check":"build","kind":"build","errors":["segfault at 0x7ffd5e2a in deadbeef12"]}]}'
d4='{"fixable":[{"check":"build","kind":"build","errors":["segfault at 0x1000 in cafe0042"]}]}'
check "first signature → new" '[ "$(bash $CI sig org/a 9 <<<"$d1")" = new ]'
check "repeat signature → seen 1" '[ "$(bash $CI sig org/a 9 <<<"$d1")" = "seen 1" ]'
check "line numbers and order ignored → seen 2" '[ "$(bash $CI sig org/a 9 <<<"$d2")" = "seen 2" ]'
check "hex ignored" '[ "$(bash $CI sig org/a 9 <<<"$d3")" = new ] && [ "$(bash $CI sig org/a 9 <<<"$d4")" = "seen 1" ]'
check "different error → new" '[ "$(bash $CI sig org/a 9 <<<"${d1/expected/missing}")" = new ]'
check "other PR keeps its own signatures" '[ "$(bash $CI sig org/a 10 <<<"$d1")" = new ] && [ -f "$SDLC_KIT_HOME/ci-sig/org_a-10" ]'
check "sig-clear forgets only that PR" 'bash $CI sig-clear org/a 10 && [ ! -e "$SDLC_KIT_HOME/ci-sig/org_a-10" ] && [ -s "$SDLC_KIT_HOME/ci-sig/org_a-9" ]'
check "non-JSON stdin → exit 2" 'bash $CI sig org/a 9 <<<"nope" 2>/dev/null; [ $? = 2 ]'

echo "# feedback"
FB="$T/fb"
mkdir -p "$FB/bin"
cat > "$FB/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ -n "${FB_FAIL:-}" ] && case "$*" in *"$FB_FAIL"*) echo "gh: HTTP 502" >&2; exit 1 ;; esac
jqx= prev=
for a in "$@"; do [ "$prev" = --jq ] && jqx=$a; prev=$a; done
out() { if [ -n "$jqx" ]; then jq -r "$jqx" "$FB/$1"; else cat "$FB/$1"; fi; }
case "$*" in
  "api graphql"*) out threads1.json; out threads2.json ;;
  "api user"*) echo me ;;
  *pulls/*/reviews*) cat "$FB/reviews.json" ;;
  *issues/*/comments*) echo '[]' ;;
  *pulls/*/comments*) cat "$FB/comments.json" ;;
esac
EOF
chmod +x "$FB/bin/gh"
export FB
thread() { printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[%s]}}}}}' "$1"; }
thread '{"isResolved":false},{"isResolved":true}' > "$FB/threads1.json"
thread '{"isResolved":false}' > "$FB/threads2.json"
echo '[{"user":{"login":"ann"},"state":"CHANGES_REQUESTED"},{"user":{"login":"bob"},"state":"CHANGES_REQUESTED"},{"user":{"login":"ann"},"state":"COMMENTED"},{"user":{"login":"bob"},"state":"APPROVED"}]' > "$FB/reviews.json"
echo '[{"id":1,"user":{"login":"bot[bot]","type":"Bot"},"in_reply_to_id":null},{"id":2,"user":{"login":"me","type":"User"},"in_reply_to_id":1},{"id":3,"user":{"login":"bot[bot]","type":"Bot"},"in_reply_to_id":null}]' > "$FB/comments.json"
fb() { PATH="$FB/bin:$PATH" bash "$CI" feedback org/a 9; }
check "threads from every page, latest review per reviewer, unreplied bot comments" '[ "$(fb)" = 4 ]'
check "a gh failure exits 1, never reads as 0" 'out=$(FB_FAIL=reviews fb 2>/dev/null); [ $? = 1 ] && [ -z "$out" ]'
check "a failed thread query exits 1" 'FB_FAIL=graphql fb >/dev/null 2>&1; [ $? = 1 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
