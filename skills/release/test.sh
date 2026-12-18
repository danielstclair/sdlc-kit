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
  "api graphql"*mergeQueueEntry*) fx member.json ;;
  "api graphql"*) fx queue.json ;;
  "api repos/"*actions/workflows*) fx workflows.json ;;
  "api repos/"*actions/permissions*) fx permissions.json ;;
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
echo '{"total_count":1,"workflows":[{"state":"active"}]}' > "$F/workflows.json"
echo '{"enabled":true}' > "$F/permissions.json"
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

echo "# bump.sh"
export B="$DIR/bump.sh"
bump_repo() {
  rm -rf "$T/b"; mkdir -p "$T/b/.claude" "$T/b/.claude-plugin" "$T/b/.codex-plugin"
  echo '{"version":{"files":[".claude-plugin/plugin.json",".codex-plugin/plugin.json"]}}' > "$T/b/.claude/release.json"
  printf '{\n  "name": "kit",\n  "version": "%s"\n}\n' "${2:-0.28.3}" > "$T/b/.claude-plugin/plugin.json"
  printf '{\n  "name": "kit",\n  "version": "0.28.3"\n}\n' > "$T/b/.codex-plugin/plugin.json"
  printf '# Changelog\n\n## Unreleased\n\n%s\n## 0.28.3 - 2026-12-18\n\n- old\n' "$1" > "$T/b/CHANGELOG.md"
}
bump_repo $'### Changed\n- tweak\n'
check "Changed only → patch bump in every manifest" 'out=$(bash $B $T/b) && grep -qx VERSION=0.28.4 <<<"$out" && [ "$(jq -r .version $T/b/.claude-plugin/plugin.json)" = 0.28.4 ] && [ "$(jq -r .version $T/b/.codex-plugin/plugin.json)" = 0.28.4 ]'
check "Unreleased becomes the dated version under a fresh Unreleased" 'grep -qx "## Unreleased" $T/b/CHANGELOG.md && grep -qE "^## 0\.28\.4 - [0-9]{4}-[0-9]{2}-[0-9]{2}$" $T/b/CHANGELOG.md && [ "$(awk "/^## Unreleased/{f=1;next} f && /^## /{exit} f && NF" $T/b/CHANGELOG.md)" = "" ] && grep -q "^- tweak" $T/b/CHANGELOG.md'
check "manifest keeps its mode and two-space format" '[ "$(stat -f %Lp $T/b/.claude-plugin/plugin.json 2>/dev/null || stat -c %a $T/b/.claude-plugin/plugin.json)" = 644 ] && grep -q "^  \"name\": \"kit\",$" $T/b/.claude-plugin/plugin.json'
bump_repo $'### Added\n- feature\n'
check "Added → minor bump" 'out=$(bash $B $T/b) && grep -qx VERSION=0.29.0 <<<"$out"'
bump_repo $'### Changed\n- x\n'
check "explicit level wins" 'out=$(bash $B $T/b major) && grep -qx VERSION=1.0.0 <<<"$out"'
bump_repo ''
check "empty Unreleased → exit 4, nothing changed" 'bash $B $T/b 2>/dev/null; [ $? = 4 ] && [ "$(jq -r .version $T/b/.claude-plugin/plugin.json)" = 0.28.3 ]'
bump_repo $'### Changed\n- x\n' 0.28.2
check "manifests that disagree → exit 5" 'bash $B $T/b 2>/dev/null; [ $? = 5 ]'
bump_repo ''
mkdir -p "$T/b/changes"
printf '### Fixed\n- fix one\n' > "$T/b/changes/a.md"
printf '### Added\n- feature two\n\n### Fixed\n- fix two\n' > "$T/b/changes/b.md"
check "fragments are assembled, grouped by heading, and deleted" 'out=$(bash $B $T/b) && grep -qx VERSION=0.29.0 <<<"$out" && grep -qx CHANGED=changes <<<"$out" && [ -z "$(ls $T/b/changes)" ] && [ "$(awk "/^## 0\.29\.0/{f=1;next} f && /^## /{exit} f && NF" $T/b/CHANGELOG.md | tr "\n" "|")" = "### Added|- feature two|### Fixed|- fix one|- fix two|" ]'
check "the old section still follows, separated by a blank line" 'grep -B1 "^## 0.28.3" $T/b/CHANGELOG.md | head -1 | grep -qx ""'
bump_repo $'### Changed\n- inline\n'
mkdir -p "$T/b/changes"; printf '### Changed\n- from fragment\n' > "$T/b/changes/c.md"
check "Unreleased lines and fragments merge into one section" 'bash $B $T/b >/dev/null && [ "$(awk "/^## 0\.28\.4/{f=1;next} f && /^## /{exit} f && NF" $T/b/CHANGELOG.md | tr "\n" "|")" = "### Changed|- inline|- from fragment|" ]'
bump_repo $'### Changed\n- x\n'
printf '# Changelog\n\n## 0.28.3 - 2026-12-18\n\n- old\n' > "$T/b/CHANGELOG.md"; mkdir -p "$T/b/changes"; printf '### Fixed\n- y\n' > "$T/b/changes/d.md"
check "a changelog with no Unreleased heading gets one above the new section" 'bash $B $T/b >/dev/null && [ "$(grep "^## " $T/b/CHANGELOG.md | tr "\n" "|")" = "## Unreleased|## 0.28.4 - $(date +%Y-%m-%d)|## 0.28.3 - 2026-12-18|" ]'
bump_repo $'### Changed\n- x\n' 1.2.3-beta
printf '{"version":"1.2.3-beta"}\n' > "$T/b/.codex-plugin/plugin.json"
check "a pre-release version → exit 5, nothing written" 'bash $B $T/b 2>/dev/null; [ $? = 5 ] && grep -q "## Unreleased" $T/b/CHANGELOG.md && ! grep -q "1.2.4" $T/b/CHANGELOG.md'
bump_repo $'### Changed\n- x\n'; rm "$T/b/CHANGELOG.md"
check "no changelog → exit 3" 'bash $B $T/b 2>/dev/null; [ $? = 3 ]'
bump_repo $'### Fixed\n- x\n'; rm "$T/b/.codex-plugin/plugin.json"
check "missing version file → exit 3" 'bash $B $T/b 2>/dev/null; [ $? = 3 ]'
bump_repo ''
mkdir -p "$T/b/changes"; printf -- '- orphan first\n' > "$T/b/changes/0.md"; printf '### Fixed\n- a\n' > "$T/b/changes/1.md"; printf -- '- orphan last\n' > "$T/b/changes/2.md"
check "lines with no heading go under Changed, never under another fragment's heading" 'bash $B $T/b >/dev/null && [ "$(awk "/^## 0\.28\.4/{f=1;next} f && /^## /{exit} f && NF" $T/b/CHANGELOG.md | tr "\n" "|")" = "### Changed|- orphan first|- orphan last|### Fixed|- a|" ]'
rm "$T/b/.claude/release.json"
check "no version config → exit 3" 'bash $B $T/b 2>/dev/null; [ $? = 3 ]'

echo "# watch-ci.sh"
W() { bash "$DIR/watch-ci.sh" o/r 7; }
pr_state() { printf '{"data":{"repository":{"pullRequest":{"state":"%s","mergeQueueEntry":%s}}}}' "$1" "${2:-null}" > "$F/member.json"; }
ok_run() { printf '{"databaseId":%s,"workflowName":"%s","status":"completed","conclusion":"%s","url":"u%s","updatedAt":"2030-01-01T00:00:00Z","createdAt":"%s","headSha":"%s"}' "$1" "$2" "$3" "$1" "$4" "${5:-abc}"; }
mq_run() { printf '{"databaseId":%s,"headBranch":"gh-readonly-queue/main/pr-7-%s","conclusion":"%s","url":"mq%s","createdAt":"%s"}' "$1" "$1" "$2" "$1" "$3"; }
pr_state MERGED
echo "[$(ok_run 1 deploy success 2030-01-01T00:00:00Z)]" > "$F/runs.json"
echo '[]' > "$F/mq.json"
check "all runs green → deployed" 'out=$(W); [ $? = 0 ] && grep -qx RESULT=deployed <<<"$out" && grep -qx MERGE_SHA=abc <<<"$out"'
echo '[]' > "$F/runs.json"
echo '{"total_count":2,"workflows":[{"state":"disabled_manually"},{"state":"disabled_inactivity"}]}' > "$F/workflows.json"
check "every workflow disabled → no_runs without the grace wait" 'out=$(INTERVAL=30 W); [ $? = 40 ] && grep -qx RESULT=no_runs <<<"$out" && grep -qx ACTIONS=disabled <<<"$out"'
echo '{"total_count":1,"workflows":[{"state":"active"}]}' > "$F/workflows.json"
echo '{"enabled":false}' > "$F/permissions.json"
check "Actions disabled for the repo → no_runs without the grace wait" 'out=$(INTERVAL=30 W); [ $? = 40 ] && grep -qx ACTIONS=disabled <<<"$out"'
echo '{"enabled":true}' > "$F/permissions.json"
echo "[$(ok_run 1 deploy success 2030-01-01T00:00:00Z)]" > "$F/runs.json"

queue
echo "[$(mq_run 8 failure 2030-01-01T00:00:00Z)]" > "$F/mq.json"
pr_state OPEN '{"id":"E"}'
check "re-enqueued PR still queued keeps waiting past an earlier failed run" 'out=$(TIMEOUT=1 W); [ $? = 30 ] && grep -qx RESULT=timeout <<<"$out" && ! grep -q RUN_ID <<<"$out"'
echo "[$(mq_run 8 failure 2030-01-01T00:00:00Z),$(mq_run 9 cancelled 2030-01-02T00:00:00Z)]" > "$F/mq.json"
pr_state OPEN
check "PR out of the queue after a cancelled run → mq_failed with the newest run" 'out=$(W); [ $? = 10 ] && grep -qx RESULT=mq_failed <<<"$out" && grep -qx RUN_ID=9 <<<"$out" && grep -qx RUN_URL=mq9 <<<"$out"'
echo "[$(mq_run 6 failure 2000-01-01T00:00:00Z)]" > "$F/mq.json"
check "PR out of the queue with no queue run since the watch began → mq_failed without RUN_ID" 'out=$(W); [ $? = 10 ] && grep -qx RESULT=mq_failed <<<"$out" && ! grep -q RUN_ID <<<"$out"'
check "one poll out of the queue is not yet a failure" 'out=$(TIMEOUT=0 W); [ $? = 30 ] && grep -qx RESULT=timeout <<<"$out"'
noqueue
echo "[$(mq_run 9 failure 2030-01-02T00:00:00Z)]" > "$F/mq.json"
check "repo without a merge queue waits for the direct merge" 'out=$(TIMEOUT=1 W); [ $? = 30 ] && grep -qx RESULT=timeout <<<"$out"'
pr_state CLOSED
check "closed PR → closed" 'out=$(W); [ $? = 10 ] && grep -qx RESULT=closed <<<"$out"'
pr_state MERGED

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
