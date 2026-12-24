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
  "pr view"*) jq -n --arg b "LOCAL-$n" --arg h "$(remote "LOCAL-$n")" '{headRefName: $b, baseRefName: "main", headRefOid: $h, state: "OPEN", isDraft: false, mergeable: "MERGEABLE", reviewDecision: ""}' | jq -r "$filter" ;;
  "pr checks"*) if [ -f "$T/ci" ]; then jq -r "$filter" "$T/ci"; else echo "no checks reported on the 'x' branch" >&2; exit 1; fi ;;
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
f recheck LOCAL-4 >/dev/null
check "a conflict needs you and leaves the worktree clean" '[ "$(stage LOCAL-4)" = needs-you ] && jq -r ".blockers[0].blocker" $H/runs/LOCAL-4.json | grep -q "conflicts with main" && [ -z "$(git -C "$(wt 4)" status --porcelain)" ]'
echo on > "$H/mode"; rm -f "$H/strikes"
ready 5; main_moves
echo '{"words":"never push","kind":"prohibition","actions":["push"],"targets":["org/app"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add >/dev/null
f recheck LOCAL-5 >/dev/null
check "a recorded prohibition on pushing holds" '[ "$(stage LOCAL-5)" = needs-you ] && jq -r ".blockers[0].blocker" $H/runs/LOCAL-5.json | grep -q "never push"'
rm -rf "$SDLC_KIT_HOME/asks"

echo "# CI ran"
echo on > "$H/mode"; rm -f "$H/strikes"
ready 6; echo '[{"bucket":"pass"}]' > "$T/ci"
check "GitHub's own green checks need no local run" 'grep -q "^merged LOCAL-6" <<<"$(f merge)"'
ready 7; echo '[{"bucket":"skipping"}]' > "$T/ci"
check "checks that were all skipped do" 'grep -q "^recheck LOCAL-7" <<<"$(f merge)"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
