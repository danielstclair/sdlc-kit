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
# Fixtures in $GH_FIX: pr checks → checks.json; api paths → branch, rules, workflows, check-runs, statuses, runs (.json).
# `<name>.late.json` replaces `<name>.json` once actions/runs has been asked GH_LATE_AFTER times (checks registering late).
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ -d "${GH_FIX:-}" ] || exit 0
[ -n "${GH_PR_CHECKS_ERROR:-}" ] && [ "$1 $2" = "pr checks" ] && { echo "$GH_PR_CHECKS_ERROR" >&2; exit 1; }
jqx=. prev=
for a in "$@"; do [ "$prev" = --jq ] && jqx=$a; prev=$a; done
case "$*" in
  *--watch*) exit 0 ;;
  "pr view"*) echo '{"baseRefName":"main"}' | jq -r "$jqx"; exit 0 ;;
  *pulls/*) echo '{"base":{"ref":"main"}}' | jq -r "$jqx"; exit 0 ;;
  "pr checks"*) name=checks ;;
  *actions/runs*) name=runs; n=$(( $(cat "$GH_FIX/n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$GH_FIX/n" ;;
  *actions/workflows*) name=workflows ;;
  *actions/permissions*) name=permissions ;;
  *rules/branches*) [ -n "${GH_RULES_FORBIDDEN:-}" ] && { echo '{"message":"Upgrade to GitHub Pro","status":"403"}'; exit 1; }; name=rules ;;
  *branches/*) name=branch ;;
  *check-runs*) name=check-runs ;;
  *statuses*) name=statuses ;;
  *) exit 0 ;;
esac
f="$GH_FIX/$name.json"
[ -n "${GH_LATE_AFTER:-}" ] && [ "$(cat "$GH_FIX/n" 2>/dev/null || echo 0)" -gt "$GH_LATE_AFTER" ] && [ -f "$GH_FIX/$name.late.json" ] && f="$GH_FIX/$name.late.json"
[ -f "$f" ] || exit 1
jq -r "$jqx" "$f"
EOF
chmod +x "$T/bin/gh"

fix() {
  rm -rf "$GH_FIX"; mkdir -p "$GH_FIX"
  echo '{}' > "$GH_FIX/branch.json"; echo '[]' > "$GH_FIX/rules.json"; echo '[]' > "$GH_FIX/statuses.json"
  echo '{"total_count":0,"workflows":[]}' > "$GH_FIX/workflows.json"; echo '{"total_count":0,"workflow_runs":[]}' > "$GH_FIX/runs.json"
  echo '{"total_count":0,"check_runs":[]}' > "$GH_FIX/check-runs.json"; echo '[]' > "$GH_FIX/checks.json"
}
runs() { local a=; for c in "$@"; do a="$a${a:+,}{\"name\":\"$c\"}"; done; echo "{\"total_count\":$#,\"check_runs\":[$a]}"; }

echo "# ci.sh wait / failed"
check "usage on missing args" 'bash $CI wait org/a 9 2>&1 | grep -q usage; [ "${PIPESTATUS[0]}" = 2 ]'
check "usage on unknown subcommand" '! bash $CI nope org/a 9 2>/dev/null'
export GH_FIX="$T/fix" CI_REGISTER_TRIES=3
fix
check "no checks registered → none" '[ "$(bash $CI wait org/a 9 bbb)" = none ]'
runs lint e2e > "$GH_FIX/check-runs.json"
echo '[{"name":"lint","bucket":"pass","link":"x","workflow":"w"},{"name":"e2e","bucket":"skipping","link":"x","workflow":"w"}]' > "$GH_FIX/checks.json"
check "pass and skipping → pass" '[ "$(bash $CI wait org/a 9 bbb)" = pass ]'
echo '[{"name":"lint","bucket":"pass","link":"x","workflow":"w"},{"name":"ci/circleci","bucket":"cancel","link":"https://circleci.com/x","workflow":""},{"name":"test","bucket":"fail","link":"https://github.com/org/a/actions/runs/42/job/7","workflow":"PR"}]' > "$GH_FIX/checks.json"
check "fail or cancel → fail" '[ "$(bash $CI wait org/a 9 bbb)" = fail ]'
check "failed lists failing checks with Actions run id" '[ "$(bash $CI failed org/a 9 | jq -sc "map(.runId)")" = "[null,\"42\"]" ]'
check "wait gives up after CI_GH_MAX_ERRORS gh errors" 'out=$(GH_PR_CHECKS_ERROR="HTTP 502" CI_GH_MAX_ERRORS=3 bash $CI wait org/a 9 bbb 2>&1); [ $? = 1 ] && grep -qx fail <<<"$out" && grep -q "failed 3 times: HTTP 502" <<<"$out"'

echo "# ci.sh wait: expected checks"
fix
echo '{"total_count":2,"workflows":[{"state":"active"},{"state":"active"}]}' > "$GH_FIX/workflows.json"
runs socket > "$GH_FIX/check-runs.json"
echo '[{"name":"socket","bucket":"pass"}]' > "$GH_FIX/checks.json"
runs socket ci addon > "$GH_FIX/check-runs.late.json"
echo '{"total_count":2,"workflow_runs":[{"status":"completed"},{"status":"completed"}]}' > "$GH_FIX/runs.late.json"
echo '[{"name":"socket","bucket":"pass"},{"name":"ci","bucket":"fail"},{"name":"addon","bucket":"pass"}]' > "$GH_FIX/checks.late.json"
check "fast external check done before Actions registers → waits for Actions (fail)" '[ "$(GH_LATE_AFTER=2 bash $CI wait org/a 9 bbb)" = fail ]'
rm -f "$GH_FIX/n"
check "Actions never register → judged on what exists" '[ "$(bash $CI wait org/a 9 bbb)" = pass ]'
fix
echo '{"protection":{"required_status_checks":{"contexts":["ci"],"checks":[{"context":"addon"}]}}}' > "$GH_FIX/branch.json"
runs socket > "$GH_FIX/check-runs.json"
echo '[{"name":"socket","bucket":"pass"}]' > "$GH_FIX/checks.json"
check "required checks never register → pending, named on stderr" 'out=$(bash $CI wait org/a 9 bbb 2>$T/err); [ "$out" = pending ] && grep -q "addon,ci" $T/err'
runs socket ci addon > "$GH_FIX/check-runs.late.json"
echo '[{"name":"socket","bucket":"pass"},{"name":"ci","bucket":"pass"},{"name":"addon","bucket":"pass"}]' > "$GH_FIX/checks.late.json"
check "required checks register late → pass" '[ "$(GH_LATE_AFTER=1 bash $CI wait org/a 9 bbb)" = pass ]'
fix
echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build"}]}}]' > "$GH_FIX/rules.json"
runs other > "$GH_FIX/check-runs.json"
check "ruleset required checks count too" '[ "$(bash $CI wait org/a 9 bbb 2>/dev/null)" = pending ]'
fix
check "403 JSON on rules/branches does not pollute required checks" '[ "$(GH_RULES_FORBIDDEN=1 bash $CI wait org/a 9 bbb 2>/dev/null)" = none ]'
fix
echo '{"total_count":1,"workflows":[{"state":"active"}]}' > "$GH_FIX/workflows.json"
runs ci > "$GH_FIX/check-runs.json"
echo '{"total_count":1,"workflow_runs":[{"status":"in_progress"}]}' > "$GH_FIX/runs.json"
echo '{"total_count":1,"workflow_runs":[{"status":"completed"}]}' > "$GH_FIX/runs.late.json"
echo '[{"name":"ci","bucket":"pass"}]' > "$GH_FIX/checks.json"
check "no pending check but an Actions run still going → keeps waiting" 'out=$(GH_LATE_AFTER=3 bash $CI wait org/a 9 bbb); [ "$out" = pass ] && [ "$(cat $GH_FIX/n)" -gt 3 ]'
fix
echo '{"total_count":2,"workflows":[{"state":"disabled_manually"},{"state":"disabled_manually"}]}' > "$GH_FIX/workflows.json"
check "every workflow disabled and nothing required → none after a short wait" '[ "$(CI_REGISTER_TRIES=24 CI_RUN_ID_POLL=0 bash $CI wait org/a 9 bbb)" = none ] && [ "$(cat $GH_FIX/n)" = 3 ]'
rm -f "$GH_FIX/n"; runs vercel > "$GH_FIX/check-runs.late.json"; echo '[{"name":"vercel","bucket":"fail"}]' > "$GH_FIX/checks.late.json"
check "Actions off still waits for an external check that registers late" '[ "$(GH_LATE_AFTER=1 CI_REGISTER_TRIES=24 CI_RUN_ID_POLL=0 bash $CI wait org/a 9 bbb)" = fail ]'
fix
echo '{"total_count":1,"workflows":[{"state":"active"}]}' > "$GH_FIX/workflows.json"; echo '{"enabled":false}' > "$GH_FIX/permissions.json"
check "Actions disabled for the repo counts as Actions off" '[ "$(CI_REGISTER_TRIES=24 CI_RUN_ID_POLL=0 bash $CI wait org/a 9 bbb)" = none ] && [ "$(cat $GH_FIX/n)" = 3 ]'
fix
echo '{"total_count":2,"workflows":[{"state":"disabled_manually"},{"state":"disabled_manually"}]}' > "$GH_FIX/workflows.json"
echo '{"protection":{"required_status_checks":{"contexts":["ci"]}}}' > "$GH_FIX/branch.json"
check "workflows disabled but checks required → still pending" '[ "$(bash $CI wait org/a 9 bbb 2>/dev/null)" = pending ]'
unset GH_FIX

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
  *issues/*/comments*) cat "$FB/issue-comments.json" ;;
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
echo '[]' > "$FB/issue-comments.json"
fb() { PATH="$FB/bin:$PATH" bash "$CI" feedback org/a 9; }
check "threads from every page, latest review per reviewer, unreplied bot comments" '[ "$(fb)" = 4 ]'
verdict='{"user":{"login":"claude[bot]"},"body":"**Claude finished**\n## Changes requested","created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}'
mine() { printf '[%s,{"user":{"login":"me"},"body":"%s","created_at":"2026-01-02T00:00:00Z"}]' "$verdict" "$1" > "$FB/issue-comments.json"; }
mine "Fixed, thanks"
check "a reply after Claude's verdict answers it" '[ "$(fb)" = 4 ]'
mine "Left over from the review of this PR"
check "the leftovers comment does not" '[ "$(fb)" = 5 ]'
echo '[]' > "$FB/issue-comments.json"
check "a gh failure exits 1, never reads as 0" 'out=$(FB_FAIL=reviews fb 2>/dev/null); [ $? = 1 ] && [ -z "$out" ]'
check "a failed thread query exits 1" 'FB_FAIL=graphql fb >/dev/null 2>&1; [ $? = 1 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
