#!/usr/bin/env bash
# shellcheck disable=SC2016
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
F="$T/fx"
export F GH_LOG="$T/gh.log" PATH="$T/bin:$PATH" INTERVAL=0 RETRY_SLEEP=0
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

mkdir -p "$T/bin" "$F"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
if [ -f "$F/flaky" ]; then
  n=$(cat "$F/flaky")
  [ "$n" -gt 0 ] && { echo $((n - 1)) > "$F/flaky"; echo "gh: network down" >&2; exit 1; }
fi
jqx= prev=
for a in "$@"; do [ "$prev" = --jq ] && jqx=$a; prev=$a; done
fx() { if [ -n "$jqx" ]; then jq -r "$jqx" "$F/$1"; else cat "$F/$1"; fi; }
case "$*" in
  "api graphql"*enqueuePullRequest*) echo POSITION=1 ;;
  "api graphql"*) fx queue.json ;;
  "api repos/"*) fx repo.json ;;
  "pr view"*) fx pr.json ;;
  "pr merge"*) ;;
  "run list"*merge_group*) fx mq.json ;;
  "run list"*--workflow*) fx newer.json ;;
  "run list"*) fx runs.json ;;
esac
EOF
chmod +x "$T/bin/gh"

echo '{"id":"PRID","baseRefName":"main","state":"MERGED","mergeCommit":{"oid":"abc"}}' > "$F/pr.json"
echo '{"allow_squash_merge":true}' > "$F/repo.json"
noqueue() { echo '{"data":{"repository":{"mergeQueue":null}}}' > "$F/queue.json"; }
queue() { echo '{"data":{"repository":{"mergeQueue":{"id":"MQ"}}}}' > "$F/queue.json"; }
M() { : > "$GH_LOG"; bash "$DIR/merge.sh" o/r 7 "$@"; }

echo "# merge.sh"
noqueue
check "no mode flag exits 2" 'M >/dev/null 2>&1; [ $? = 2 ]'
check "--head without an oid exits 2" 'M --head >/dev/null 2>&1; [ $? = 2 ]'
check "dry run prints the mode and merges nothing" '[ "$(M --dry-run)" = MODE=squash ] && ! grep -q "pr merge" $GH_LOG'
check "merge is pinned to the approved head" 'M --head deadbeef >/dev/null && grep -qx "pr merge 7 --repo o/r --squash --match-head-commit deadbeef" $GH_LOG'
queue
check "queue dry run enqueues nothing" '[ "$(M --dry-run)" = MODE=queue ] && ! grep -q enqueue $GH_LOG'
check "enqueue is pinned to the approved head" 'out=$(M --head deadbeef) && grep -q POSITION=1 <<<"$out" && grep -q "expectedHeadOid" $GH_LOG && grep -q "head=deadbeef" $GH_LOG'

echo "# watch-ci.sh"
W() { bash "$DIR/watch-ci.sh" o/r 7; }
ok_run() { printf '{"databaseId":%s,"workflowName":"%s","status":"completed","conclusion":"%s","url":"u%s","updatedAt":"2030-01-01T00:00:00Z","createdAt":"%s","headSha":"%s"}' "$1" "$2" "$3" "$1" "$4" "${5:-abc}"; }
echo "[$(ok_run 1 deploy success 2030-01-01T00:00:00Z)]" > "$F/runs.json"
echo '[]' > "$F/mq.json"
check "all runs green → deployed" 'out=$(W); [ $? = 0 ] && grep -qx RESULT=deployed <<<"$out" && grep -qx MERGE_SHA=abc <<<"$out"'

echo '{"state":"OPEN"}' > "$F/pr.json"
echo '[{"databaseId":9,"headBranch":"gh-readonly-queue/main/pr-7-x","conclusion":"failure","url":"old","createdAt":"2000-01-01T00:00:00Z"}]' > "$F/mq.json"
check "a merge-queue failure from before this watch is ignored" 'out=$(TIMEOUT=0 W); [ $? = 30 ] && grep -qx RESULT=timeout <<<"$out"'
echo '[{"databaseId":9,"headBranch":"gh-readonly-queue/main/pr-7-x","conclusion":"failure","url":"new","createdAt":"2999-01-01T00:00:00Z"}]' > "$F/mq.json"
check "a fresh merge-queue failure → mq_failed" 'out=$(W); [ $? = 10 ] && grep -qx RESULT=mq_failed <<<"$out" && grep -qx RUN_URL=new <<<"$out"'
echo '{"state":"MERGED","baseRefName":"main","mergeCommit":{"oid":"abc"}}' > "$F/pr.json"

echo "[$(ok_run 1 deploy cancelled 2030-01-01T00:00:00Z)]" > "$F/runs.json"
echo "[$(ok_run 2 deploy success 2020-01-01T00:00:00Z old)]" > "$F/newer.json"
check "an older run is not taken as the one that shipped ours" 'out=$(TIMEOUT=0 W); [ $? = 30 ] && ! grep -q DEPLOYED_SHA <<<"$out"'
echo "[$(ok_run 3 deploy success 2030-01-02T00:00:00Z new),$(ok_run 2 deploy success 2020-01-01T00:00:00Z old)]" > "$F/newer.json"
check "a newer run ships ours → deployed with DEPLOYED_SHA" 'out=$(W); [ $? = 0 ] && grep -qx DEPLOYED_SHA=new <<<"$out" && grep -qx OVERLAP=1 <<<"$out"'

echo "[$(ok_run 1 deploy failure 2030-01-01T00:00:00Z)]" > "$F/runs.json"
check "failed post-merge run → deploy_failed" 'out=$(W); [ $? = 20 ] && grep -qx RESULT=deploy_failed <<<"$out"'

echo "[$(ok_run 1 deploy success 2030-01-01T00:00:00Z)]" > "$F/runs.json"
echo 3 > "$F/flaky"
check "gh failing briefly is retried" 'out=$(W 2>/dev/null); [ $? = 0 ] && grep -qx RESULT=deployed <<<"$out"'
echo 99 > "$F/flaky"
check "gh failing for good → RESULT=error, exit 50" 'out=$(W 2>/dev/null); [ $? = 50 ] && [ "$(tail -1 <<<"$out")" = RESULT=error ]'
rm -f "$F/flaky"

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
