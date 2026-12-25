#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory"
export CLAUDE_CODE_SESSION_ID=chef T H SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$T/guard" SDLC_FACTORY_NO_OPEN=1 SDLC_FACTORY_SETTLE=0 PATH="$T/bin:$PATH"
unset SDLC_TRACKER SDLC_ASKS_LEDGER SDLC_MERGE_GATE
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin" "$T/userconfig" "$H"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/claude"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
filter=. prev= n=
for a in "$@"; do
  [ "$prev" != --jq ] || filter=$a
  case "$a" in https://github.com/org/app/pull/*) n=${a##*/} ;; esac
  prev=$a
done
[[ ! ${3:-} =~ ^[0-9]+$ ]] || n=$3
remote() { git --git-dir "$T/remotes/org/app.git" rev-parse "$1"; }
case "$*" in
  "pr view "*"id,baseRefName"*) echo "PR main" ;;
  "pr view"*) jq -n --arg b "LOCAL-$n" --arg h "$(remote "LOCAL-$n")" '{headRefName: (env.HEAD_BRANCH // $b), isCrossRepository: (env.FORK == "1"), baseRefName: (env.BASE // "main"), headRefOid: $h, state: "OPEN", isDraft: false, mergeable: (env.MERGEABLE // "MERGEABLE"), reviewDecision: ""}' | jq -r "$filter" ;;
  "pr checks"*) [ ! -f "$T/down" ] || { echo "HTTP 502" >&2; exit 1; }; if [ -f "$T/ci" ]; then jq -r "$filter" "$T/ci"; else echo "no checks reported on the 'x' branch" >&2; exit 1; fi ;;
  "pr diff"*) [ ! -f "$T/no-diff" ] || exit 1; git --git-dir "$T/remotes/org/app.git" diff "main...LOCAL-$3" ;;
  "pr merge"*) echo "$*" >> "$T/merges" ;;
  "api graphql"*mergeQueue\(*) [ ! -f "$T/merge-queue" ] || echo q1 ;;
  "api graphql"*isInMergeQueue*) echo false ;;
  "api graphql"*enqueuePullRequest*) echo x >> "$T/enqueued"; echo 1 ;;
  "api graphql"*) ;;
  "api repos/org/app/commits/main"*) remote main ;;
  "api repos/org/app/compare/"*diff) git --git-dir "$T/remotes/org/app.git" diff "${2##*/}" ;;
  "api repos/org/app/compare/"*length*) range=${2##*/}; echo "$(git --git-dir "$T/remotes/org/app.git" merge-base "${range%...*}" "${range#*...}") true" ;;
  "api repos/org/app/compare/"*) range=${2##*/}; git --git-dir "$T/remotes/org/app.git" merge-base "${range%...*}" "${range#*...}" ;;
  "api repos/org/app/pulls/"*) jq -n --arg n "${2##*/}" --arg h "$(remote "LOCAL-${2##*/}")" '{number: ($n | tonumber), html_url: "https://github.com/org/app/pull/\($n)", head: {sha: $h}, base: {ref: "main"}}' | jq -r "$filter" ;;
  "api repos/org/app --jq .default_branch"*) echo main ;;
  "api repos/"*) echo squash ;;
esac
EOF
chmod +x "$T/bin/"*
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$T/remotes/org/app.git"
git clone -q "$T/remotes/org/app.git" "$T/app" 2>/dev/null
app() { git -C "$T/app" "$@"; }
app checkout -q -b main; mkdir -p "$T/app/.claude"
printf '.claude/worktrees\n' > "$T/app/.gitignore"
echo '{"tracker":"file","commands":{"test":"! test -f broken"}}' > "$T/app/.claude/sdlc.json"
echo base > "$T/app/shared"; app add -A; app commit -qm init; app push -q origin main
f() { bash "$RUN" "$@"; }
stage() { cat "$H/stage/$1"; }
wt() { echo "$T/app/.claude/worktrees/LOCAL-$1"; }
ready() {
  app worktree add -q -b "LOCAL-$1" "$(wt "$1")" origin/main
  echo "$1" > "$(wt "$1")/${2:-f$1}"; git -C "$(wt "$1")" add -A; git -C "$(wt "$1")" commit -qm "$1"; git -C "$(wt "$1")" push -q origin "LOCAL-$1"
  f intake "LOCAL-$1@$T/app" >/dev/null
  printf 'SDLC-HANDOFF: {"pr":"https://github.com/org/app/pull/%s","ci":"none","ticket":{"moved":true},"blockers":[]}\n' "$1" | f finish "LOCAL-$1" >/dev/null
}
main_moves() { echo "$RANDOM" > "$T/app/${1:-other}"; app add -A; app commit -qm moved; app push -q origin main; }
touch "$H/watch" "$H/automerge"; echo on > "$H/mode"
asks() { bash "$PLUGIN/skills/sdlc/asks.sh" "$@" --ledger repo-org_app; }
reviewed() { bash "$PLUGIN/skills/review/reviewed.sh" "$@"; }
head_of() { git --git-dir "$T/remotes/org/app.git" rev-parse "LOCAL-$1"; }
base_of() { git --git-dir "$T/remotes/org/app.git" merge-base main "LOCAL-$1"; }
review() { echo "${2:-[]}" | reviewed mark org/app "$1" "${3:-standard}" "$(head_of "$1")" "$(base_of "$1")" - >/dev/null; }
edit_run() { jq "$2" "$H/runs/LOCAL-$1.json" > "$T/run.json" && cp "$T/run.json" "$H/runs/LOCAL-$1.json"; }
ended_before_now() { edit_run "$1" '.ended = now - 60'; }
review_took_too_long() { edit_run "$1" '.review_asked = 0'; }
allows() { asks check merge "org/app#$1" --sha "$(head_of "$1")" --factory "LOCAL-${2:-$1}" > "$T/out"; }
merged() { grep -q "^pr merge $1 " "$T/merges" 2>/dev/null; }
A=$(jq -cn '{words: "Do not push, open a pull request, or merge unless I ask", kind: "prohibition", actions: ["push", "publish", "merge"], targets: ["org/app"]}' | asks add)
asks except-factory "$A" --evidence "factory runs only, once local checks and review pass" >/dev/null

echo "# checks, then a review of the factory's own"
ready 1; review 1; edit_run 1 '.ended = now + 60'
out=$(f merge)
check "the local checks come first" 'grep -q "^recheck LOCAL-1 .*not run on" <<<"$out"'
check "a review the cook recorded before it ended does not count, so one runs beside them" 'grep -q "^review LOCAL-1 https://github.com/org/app/pull/1: .*same commit" <<<"$out"'
f recheck LOCAL-1 >/dev/null
check "while that review runs it is not asked for again" 'grep -q "^waiting LOCAL-1 .*review" <<<"$(f merge)" && [ "$(jq .reviews $H/runs/LOCAL-1.json)" = 1 ]'
ended_before_now 1; review 1 '[{"file":"a","line":1,"issue":"loses data"}]'
check "high findings hold it" 'grep -q "^waiting LOCAL-1 .*high:1" <<<"$(f merge)" && ! merged 1'
review 1 '[]' quick
check "a quick review is not enough" 'grep -q "^waiting LOCAL-1 .*quick" <<<"$(f merge)" && ! merged 1'
review 1
check "only the factory's check sees the exception" 'allows 1 && ! asks check merge org/app#1 --sha "$(head_of 1)" >/dev/null'
check "a clean one lets it merge" 'grep -q "^merged LOCAL-1 " <<<"$(f merge)" && merged 1'

echo "# what it never covers"
ready 2; f recheck LOCAL-2 >/dev/null; ended_before_now 2; review 2
check "the PR is ready to go" 'allows 2'
check "another run's PR" '! allows 2 1 && ! asks check merge org/app#9 --sha "$(head_of 2)" --factory LOCAL-2 >/dev/null'
check "a PR from another branch, a fork, or into another branch" '! HEAD_BRANCH=x allows 2 && ! FORK=1 allows 2 && ! BASE=release allows 2'
check "another commit than the PR's latest" '! asks check merge org/app#2 --sha "$(base_of 2)" --factory LOCAL-2 >/dev/null'
check "releasing or deleting" '! bash "$RUN" covers LOCAL-2 release org/app#2 >/dev/null && ! bash "$RUN" covers LOCAL-2 destroy org/app#2 >/dev/null'
echo '[{"bucket":"pass"}]' > "$T/ci"; mv "$H/../kit/checks" "$T/kept"
check "green checks on GitHub do not replace the local ones" 'grep -q "^recheck LOCAL-2 " <<<"$(f merge)" && ! merged 2'
mv "$T/kept" "$H/../kit/checks"; rm "$T/ci"
reviewed skip org/app 2 "$(head_of 2)" >/dev/null; edit_run 2 '.ended = now + 60'
check "a skipped review" '! allows 2'
ended_before_now 2; review 2
B=$(jq -cn '{words: "Never merge on a Friday", kind: "prohibition", actions: ["merge"], targets: ["org/app"]}' | asks add)
check "a second rule without an exception still holds it" 'out=$(f merge); grep -q "^waiting LOCAL-2 " <<<"$out" && ! grep -qE "^(recheck|review) LOCAL-2" <<<"$out" && ! merged 2'
asks withdraw "$B" --evidence test >/dev/null

echo "# the base moves"
main_moves
f recheck LOCAL-2 >/dev/null
check "the review still counts when the change is the same" 'grep -q "^merged LOCAL-2 " <<<"$(f merge)"'

ready 6; f recheck LOCAL-6 >/dev/null; f merge >/dev/null
main_moves
check "a review that is running is not cut off by a new base" 'grep -q "^waiting LOCAL-6 .*review comes first" <<<"$(f merge)"'
sleep 1; ended_before_now 6; review 6
check "once it is in, the base comes in and the PR merges" 'grep -q "^recheck LOCAL-6 " <<<"$(f merge)" && f recheck LOCAL-6 >/dev/null && grep -q "^merged LOCAL-6 " <<<"$(f merge)"'

touch "$T/no-diff"; ready 7; f recheck LOCAL-7 >/dev/null; ended_before_now 7; review 7
check "a PR too large for GitHub to show its diff merges on a review of that commit" 'grep -q "^merged LOCAL-7 " <<<"$(f merge)"'
rm "$T/no-diff"

echo "# checks and review side by side"
printf '#!/bin/sh\necho "$*" >> "%s/deps"\n' "$T" > "$T/bin/go"; chmod +x "$T/bin/go"
ready 8; echo 'module app' > "$T/app/go.mod"; main_moves
out=$(f merge); shared=$(head_of 8)
check "the base comes in first, then both are asked for" 'grep -q "^recheck LOCAL-8 " <<<"$out" && grep -q "^review LOCAL-8 .*same commit" <<<"$out" && git --git-dir "$T/remotes/org/app.git" merge-base --is-ancestor main "$shared"'
f recheck LOCAL-8 > "$T/out"
check "the checks run on that commit, with the dependencies the base brought" 'grep -q "LOCAL-8 rechecked" $T/out && [ "$(head_of 8)" = "$shared" ] && [ -f "$SDLC_KIT_HOME/checks/$shared.json" ] && grep -q "mod download" $T/deps'
check "passing checks still wait for the review" 'grep -q "^waiting LOCAL-8 .*review was asked for" <<<"$(f merge)" && ! merged 8'
sleep 1; ended_before_now 8; review 8
check "and then nothing has to run again" 'grep -q "^merged LOCAL-8 " <<<"$(f merge)"'

ready 9; f merge >/dev/null; shared=$(head_of 9); from=$(base_of 9)
echo top > "$T/moved"; cat "$T/app/shared" >> "$T/moved"; cp "$T/moved" "$T/app/shared"; main_moves
f recheck LOCAL-9 >/dev/null; sleep 1; ended_before_now 9
echo '[]' | reviewed mark org/app 9 standard "$shared" "$from" - >/dev/null
check "a review that ends after the base came in once more still counts" '[ "$(head_of 9)" != "$shared" ] && grep -q "^merged LOCAL-9 " <<<"$(f merge)"'
ready 10 shared; main_moves shared; before=$(head_of 10)
check "a conflict asks for no review" 'out=$(f merge); grep -q "^recheck LOCAL-10 " <<<"$out" && ! grep -q "^review LOCAL-10" <<<"$out" && [ "$(head_of 10)" = "$before" ]'
f cancel LOCAL-10 >/dev/null

echo "# it ends"
ready 3; f recheck LOCAL-3 >/dev/null
for n in 1 2 3; do
  check "review $n is asked for" 'grep -q "^review LOCAL-3 " <<<"$(f merge)"'
  review_took_too_long 3
done
check "after three without a clean result the user decides" 'grep -q "^waiting LOCAL-3 .*3 reviews" <<<"$(f merge)" && [ "$(stage LOCAL-3)" = needs-you ] && grep -q "3 reviews" <<<"$(jq -r ".blockers[0].blocker" $H/runs/LOCAL-3.json)"'
ready 4; f recheck LOCAL-4 >/dev/null; f merge >/dev/null
f resume LOCAL-4 "fix the finding" >/dev/null; f claim --factory >/dev/null
check "going on with the work keeps the count" '[ "$(jq .reviews $H/runs/LOCAL-4.json)" = 1 ]'
f cancel LOCAL-4 >/dev/null

echo "# a release asked for after a stop"
f send LOCAL-3 "release LOCAL-3" >/dev/null; f intent LOCAL-3 release "release LOCAL-3" >/dev/null
check "it needs the same review" 'grep -q "^review LOCAL-3 " <<<"$(f release LOCAL-3)"'
main_moves
check "which a new base does not cut off either" 'grep -q "^waiting LOCAL-3 .*review comes first" <<<"$(f release LOCAL-3)"'
sleep 1; ended_before_now 3; review 3; f recheck LOCAL-3 >/dev/null
check "and then goes ahead" 'grep -q "^announced" <<<"$(f release LOCAL-3)"'

touch "$T/merge-queue"
export SDLC_FACTORY_QUEUE_GRACE=0
queued_times() { [ "$(wc -l < "$T/enqueued" | tr -d ' ')" = "$1" ]; }
f release LOCAL-3 --now > "$T/out"; f status >/dev/null
check "dropped by a merge queue, it is put back once" 'grep -q "^queued LOCAL-3" $T/out && queued_times 2'
check "which the exception covers" 'allows 3'
f send LOCAL-3 "wait" >/dev/null; f intent LOCAL-3 hold "wait" >/dev/null
edit_run 3 '.enqueued = {at: 0, tries: 1}'
check "but not after a hold" '! allows 3 && f status >/dev/null && queued_times 2 && ! merged 3'
rm "$T/merge-queue"

echo "# without an exception nothing changes"
asks withdraw "$A" --evidence test >/dev/null
ready 5; f recheck LOCAL-5 >/dev/null
jq -cn '{words: "Merging is allowed for factory runs", kind: "approval", actions: ["merge"], targets: ["org/app"]}' | asks add >/dev/null
SDLC_CONFIG_HOME="$T/userconfig" bash "$PLUGIN/skills/guards/guards.sh" on review >/dev/null 2>&1
check "an ask that only talks about factory runs does not skip the merge gate" 'grep -q "^waiting LOCAL-5 " <<<"$(f merge)" && ! merged 5'
SDLC_CONFIG_HOME="$T/userconfig" bash "$PLUGIN/skills/guards/guards.sh" off review >/dev/null 2>&1
check "no review of the factory's own is needed" 'grep -q "^merged LOCAL-5 " <<<"$(f merge)"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
