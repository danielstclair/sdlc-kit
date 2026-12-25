#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory"
export T H SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$T/guard" SDLC_FACTORY_NO_OPEN=1 SDLC_FACTORY_SETTLE=0 PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER SDLC_MERGE_GATE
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
remote() { git --git-dir "$T/remotes/org/app.git" rev-parse "$1"; }
case "$*" in
  "pr view "*"id,baseRefName"*) echo "PR main" ;;
  "pr view"*) jq -n --arg b "LOCAL-$n" --arg h "$(remote "LOCAL-$n")" '{headRefName: $b, baseRefName: "main", headRefOid: $h, state: "OPEN", isDraft: false, mergeable: (env.MERGEABLE // "MERGEABLE"), reviewDecision: ""}' | jq -r "$filter" ;;
  "pr checks"*) [ ! -f "$T/down" ] || { echo "HTTP 502" >&2; exit 1; }; if [ -f "$T/ci" ]; then jq -r "$filter" "$T/ci"; else echo "no checks reported on the 'x' branch" >&2; exit 1; fi ;;
  "pr merge"*) echo "$*" >> "$T/merges" ;;
  "api graphql"*) ;;
  "api repos/org/app/commits/main"*) remote main ;;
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
ready 1; ready 2

echo "# no CI: the factory's own checks decide"
out=$(f merge)
check "nothing merges unchecked, and one PR at a time is sent to its checks" 'grep -q "^recheck LOCAL-1 .*not run on" <<<"$out" && grep -q "^waiting LOCAL-2 .*not run on" <<<"$out" && [ ! -f $T/merges ]'
check "a passing run lets that PR merge, and only that one" 'grep -q "LOCAL-1 rechecked" <<<"$(f recheck LOCAL-1)" && grep -q "^merged LOCAL-1" <<<"$(f merge)" && [ "$(grep -c . $T/merges)" = 1 ]'

echo "# the base moved"
main_moves
before=$(git --git-dir "$T/remotes/org/app.git" rev-parse LOCAL-2)
f recheck LOCAL-2 >/dev/null
check "the branch gets the latest base by a plain push" '[ "$(git --git-dir $T/remotes/org/app.git rev-parse LOCAL-2)" != "$before" ] && git --git-dir "$T/remotes/org/app.git" merge-base --is-ancestor main LOCAL-2 && git --git-dir "$T/remotes/org/app.git" merge-base --is-ancestor "$before" LOCAL-2'
main_moves
check "a result from before the base moved again does not count" 'grep -q "^recheck LOCAL-2 .*before the latest commit" <<<"$(f merge)"'
f recheck LOCAL-2 >/dev/null
check "checked with the latest base, it merges" 'grep -q "^merged LOCAL-2" <<<"$(f merge)"'

echo "# what stops a run"
ready 3; main_moves broken
before=$(git --git-dir "$T/remotes/org/app.git" rev-parse LOCAL-3)
f recheck LOCAL-3 >/dev/null
check "a failure with the latest base needs you, and is not pushed" '[ "$(stage LOCAL-3)" = needs-you ] && jq -r ".blockers[0].blocker" $H/runs/LOCAL-3.json | grep -q "local checks fail.*test: FAIL" && [ "$(git --git-dir $T/remotes/org/app.git rev-parse LOCAL-3)" = "$before" ]'
app rm -q broken; app commit -qm fixed; app push -q origin main
ready 4 shared; main_moves shared
check "a PR GitHub calls conflicting is sent to a recheck" 'grep -q "^recheck LOCAL-4 .*CONFLICTING" <<<"$(MERGEABLE=CONFLICTING f merge)"'
f recheck LOCAL-4 >/dev/null
check "a conflict needs you and leaves the worktree clean" '[ "$(stage LOCAL-4)" = needs-you ] && jq -r ".blockers[0].blocker" $H/runs/LOCAL-4.json | grep -q "conflicts with main" && [ -z "$(git -C "$(wt 4)" status --porcelain)" ]'
echo on > "$H/mode"; rm -f "$H/strikes"
ready 5; main_moves
echo '{"words":"never push","kind":"prohibition","actions":["push"],"targets":["org/app"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add >/dev/null
f recheck LOCAL-5 >/dev/null
check "a recorded prohibition on pushing holds" '[ "$(stage LOCAL-5)" = needs-you ] && jq -r ".blockers[0].blocker" $H/runs/LOCAL-5.json | grep -q "never push"'
rm -rf "$SDLC_KIT_HOME/asks"

echo "# one at a time, and nothing newer is overwritten"
fresh() { echo on > "$H/mode"; rm -f "$H/strikes"; }
remote() { git --git-dir "$T/remotes/org/app.git" rev-parse "$1"; }
fresh; ready 10
sleep 60 & echo $! > "$H/recheck.pid"
check "a second recheck is refused, and merge offers none" 'grep -q "another recheck" <<<"$(f recheck LOCAL-10)" && grep -q "^waiting LOCAL-10" <<<"$(f merge)"'
kill %1; wait 2>/dev/null
busy() { rm -f "$T/held" "$T/free"; bash "$PLUGIN/skills/deliver/full-run.sh" run "$T/app" 'touch "$T/held"; while [ ! -e "$T/free" ]; do sleep 0.1; done' & for _ in $(seq 100); do [ ! -e "$T/held" ] || break; sleep 0.1; done; }
busy
check "a full test run elsewhere on the machine makes it wait, then try again later" 'out=$(SDLC_FULL_RUN_WAIT=0 f recheck LOCAL-10 2>/dev/null); [ $? = 1 ] && grep -q "another full test run" <<<"$out" && [ "$(stage LOCAL-10)" = ready ] && [ ! -e $H/recheck.pid ]'
touch "$T/free"; wait
app checkout -q main; app pull -q
slow() { jq --arg c "$1" '.commands.test = $c' "$T/app/.claude/sdlc.json" > "$T/c" && cp "$T/c" "$T/app/.claude/sdlc.json"; app add -A; app commit -qm "$2"; app push -q origin main; }
slow 'touch "$T/started"; while [ ! -e "$T/go" ]; do sleep 0.1; done' slow
before=$(remote LOCAL-10)
f recheck LOCAL-10 > "$T/out" & job=$!
for _ in $(seq 100); do [ ! -e "$T/started" ] || break; sleep 0.1; done
f cancel LOCAL-10 >/dev/null; touch "$T/go"; wait $job
check "a run cancelled during its checks stays cancelled and is not pushed" '[ "$(stage LOCAL-10)" = cancelled ] && [ "$(remote LOCAL-10)" = "$before" ] && grep -q "changed meanwhile" $T/out'

echo "# a recheck that died before its push"
rm "$T/go" "$T/started"; ready 11; main_moves
before=$(remote LOCAL-11)
f recheck LOCAL-11 >/dev/null 2>&1 & job=$!
for _ in $(seq 100); do [ ! -e "$T/started" ] || break; sleep 0.1; done
kill -9 "$(cat "$H/recheck.pid")"; wait $job 2>/dev/null; touch "$T/go"
check "left an unpushed merge" '[ "$(git -C "$(wt 11)" rev-parse HEAD)" != "$before" ] && [ "$(remote LOCAL-11)" = "$before" ]'
main_moves
check "the next one goes on from it" 'grep -q "LOCAL-11 rechecked" <<<"$(f recheck LOCAL-11)" && grep -q "^merged LOCAL-11" <<<"$(f merge)"'
slow '! test -f broken' normal

echo "# worktrees"
fresh; ready 12; ready 13
git -C "$(wt 12)" commit -q --allow-empty -m unpushed
f recheck LOCAL-12 >/dev/null
check "unpushed work of a cook is never merged over" '[ "$(stage LOCAL-12)" = needs-you ] && jq -r ".blockers[0].blocker" $H/runs/LOCAL-12.json | grep -q "not at the PR"'
app worktree remove --force "$(wt 13)"
f recheck LOCAL-13 >/dev/null
check "a missing worktree says so" 'jq -r ".blockers[0].blocker" $H/runs/LOCAL-13.json | grep -q "worktree is gone"'

echo "# a release asked for after a stop"
fresh; ready 14; main_moves broken; f recheck LOCAL-14 >/dev/null
app rm -q broken; app commit -qm fixed; app push -q origin main
check "it is sent to its checks" 'grep -q "^recheck LOCAL-14" <<<"$(f release LOCAL-14 --now)"'
check "and merges once they pass" 'grep -q "LOCAL-14 rechecked" <<<"$(f recheck LOCAL-14)" && grep -q "^merged LOCAL-14" <<<"$(f release LOCAL-14 --now)"'

echo "# a repo with CI"
printf '#!/bin/sh\n[ "$1" = -c ] || { echo "  File: fs"; exit 1; }\nexec /usr/bin/stat -f %%m "$3"\n' > "$T/bin/gnu-stat"
[ "$(uname)" != Darwin ] || cp "$T/bin/gnu-stat" "$T/bin/stat"; chmod +x "$T/bin/"*
fresh; ready 16; main_moves
echo '[{"bucket":"pass"}]' > "$T/ci"
f recheck LOCAL-16 >/dev/null
rm "$T/ci"
check "waits for GitHub's checks to start on the head it pushed" 'grep -q "^waiting LOCAL-16 .*have not started" <<<"$(f merge)"'
main_moves; f recheck LOCAL-16 >/dev/null
check "also when the base moves again before they do" 'grep -q "^waiting LOCAL-16 .*have not started" <<<"$(f merge)"'
echo '[{"bucket":"pass"}]' > "$T/ci"
check "and merges on them" 'grep -q "^merged LOCAL-16" <<<"$(f merge)"'
rm "$T/ci"

fresh; ready 22; main_moves
echo '[{"bucket":"pass"}]' > "$T/ci"
f recheck LOCAL-22 >/dev/null
echo '[{"bucket":"skipping"}]' > "$T/ci"
check "a skipped one that starts first does not end the wait" 'grep -q "^waiting LOCAL-22 .*have not started" <<<"$(f merge)"'
rm "$T/ci"
check "but not for ever: then its own checks decide" 'grep -q "^merged LOCAL-22" <<<"$(SDLC_FACTORY_CI_WAIT=0 f merge)"'
fresh; ready 20; main_moves
echo '[{"bucket":"skipping"}]' > "$T/ci"
f recheck LOCAL-20 >/dev/null
check "checks that only skip are not waited for" 'grep -q "^merged LOCAL-20" <<<"$(f merge)"'
rm "$T/ci"
ready 21; main_moves; before=$(remote LOCAL-21); touch "$T/down"
f recheck LOCAL-21 >/dev/null
check "checks that cannot be read push nothing and blame no one" '[ "$(remote LOCAL-21)" = "$before" ] && [ "$(stage LOCAL-21)" = ready ]'
rm "$T/down"; f cancel LOCAL-21 >/dev/null

echo "# what is not the PR's fault"
fresh; ready 17
git -C "$(wt 17)" remote set-url origin "$T/remotes/old/app.git"; mkdir -p "$T/remotes/old"; ln -s "$T/remotes/org/app.git" "$T/remotes/old/app.git"
f recheck LOCAL-17 >/dev/null
check "a repo that was renamed still finds its results" 'grep -q "^merged LOCAL-17" <<<"$(f merge)"'
git -C "$(wt 17)" remote set-url origin "$T/remotes/org/app.git"
fresh; ready 18; main_moves mine; echo x > "$(wt 18)/mine"
f recheck LOCAL-18 >/dev/null
check "a merge git refuses is not called a conflict" 'jq -r ".blockers[0].blocker" $H/runs/LOCAL-18.json | grep -q "does not merge into LOCAL-18.*mine"'
fresh; ready 19
git -C "$(wt 19)" remote set-url origin "$T/gone.git"
f recheck LOCAL-19 >/dev/null
check "an origin git cannot reach asks for you instead of blocking the others" '[ "$(stage LOCAL-19)" = needs-you ] && [ ! -e $H/recheck.pid ]'
git -C "$(wt 19)" remote set-url origin "$T/remotes/org/app.git"

echo "# dependencies"
fresh; ready 15
printf '#!/bin/sh\necho "$*" >> "%s/deps"\n' "$T" > "$T/bin/go"; chmod +x "$T/bin/go"
echo 'module app' > "$T/app/go.mod"; app add -A; app commit -qm lock; app push -q origin main
f recheck LOCAL-15 >/dev/null
check "a lockfile the base changed is installed before the checks" 'grep -q "mod download" $T/deps && [ "$(stage LOCAL-15)" = ready ]'

echo "# CI ran"
echo on > "$H/mode"; rm -f "$H/strikes"
ready 6; echo '[{"bucket":"pass"}]' > "$T/ci"
check "GitHub's own green checks need no local run" 'grep -q "^merged LOCAL-6" <<<"$(f merge)"'
ready 7; echo '[{"bucket":"skipping"}]' > "$T/ci"
check "checks that were all skipped do" 'grep -q "^recheck LOCAL-7" <<<"$(f merge)"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
