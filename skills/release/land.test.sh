#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
export T SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig" SDLC_FACTORY_HOME="$T/factory" SDLC_GUARD_DIR="$T/guard" PATH="$T/bin:$PATH"
export CI_REGISTER_TRIES=1 CI_REGISTER_WAIT=0 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset CLAUDE_CODE_SESSION_ID SDLC_TRACKER SDLC_ASKS_LEDGER SDLC_MERGE_GATE
trap 'rm -rf "${T:?}"' EXIT
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

mkdir -p "$T/bin" "$T/userconfig" "$T/factory" "$T/guard" "$T/pr"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
filter=. prev=
for a in "$@"; do [ "$prev" != --jq ] || filter=$a; prev=$a; done
[ ! -f "$T/down" ] || ! grep -q "^$(cat "$T/down")" <<<"$*" || { rm "$T/down"; exit 1; }
origin() { git --git-dir "$T/remotes/org/app.git" "$@"; }
case "$*" in
  "pr view "*) jq --arg h "$(origin rev-parse "b$3" 2>/dev/null)" --arg b "b$3" '{state: "OPEN", headRefName: $b, baseRefName: "main", headRefOid: $h, isCrossRepository: false} + .' "$T/pr/$3" | jq -r "$filter" ;;
  "pr diff "*) origin diff "main...b$3" ;;
  "pr checks"*) echo "no checks reported" >&2; exit 1 ;;
  "api repos/org/app --jq"*) echo main ;;
  "api repos/org/app/branches/"*) echo '{"protected": false}' | jq -r "$filter" ;;
  "api repos/org/app/actions/permissions"*) echo false ;;
  "api repos/org/app/actions/workflows"*) echo "0 0" ;;
  "api repos/org/app/pulls/"*) echo main ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"
chmod +x "$T/bin/"*
git init -q --bare -b main "$T/remotes/org/app.git"
git clone -q "$T/remotes/org/app.git" "$T/app" 2>/dev/null
app() { git -C "$T/app" "$@"; }
app checkout -q -b main; mkdir -p "$T/app/.claude"
echo '{"tracker":"file","commands":{"test":"! test -f broken"}}' > "$T/app/.claude/sdlc.json"
echo base > "$T/app/shared"; app add -A; app commit -qm init; app push -q origin main

land() { local cmd=$1; shift; bash "$PLUGIN/skills/release/land.sh" "$cmd" "$@" --dir "$T/app" 2>"$T/err"; }
start() { bash "$PLUGIN/skills/release/land.sh" start "$T/app" "$1" "review, fix and merge" 2>"$T/err"; }
asks() { bash "$PLUGIN/skills/sdlc/asks.sh" "$@"; }
pr() {
  local at; at=$(app rev-parse HEAD)
  app checkout -q -b "b$1" origin/main; echo "$1" > "$T/app/f$1"; app add -A; app commit -qm "pr $1"; app push -q origin "b$1"
  app checkout -q main; app branch -q -D "b$1"; echo '{}' > "$T/pr/$1"
}
wt() { echo "$T/app/.claude/worktrees/b$1"; }
fix() { echo "$RANDOM$RANDOM" >> "$(wt "$1")/f$1"; git -C "$(wt "$1")" commit -qam fix; git -C "$(wt "$1")" push -q origin "HEAD:b$1"; }
reviewed() { bash "$PLUGIN/skills/review/reviewed.sh" mark org/app "$1" standard "$(git -C "$(wt "$1")" rev-parse HEAD)" "$(git -C "$(wt "$1")" merge-base HEAD origin/main)" 0 >/dev/null; }
bug() { jq -cn --arg i "$1" --arg s "${2:-medium}" '{file: "a.ts", line: 1, severity: $s, issue: $i, fix: "x"}'; }
found() { jq -cs '{earlier: [], findings: .}'; }
verdict() { jq -cn --arg id "$1" --arg v "$2" '{earlier: [{id: $id, verdict: $v, evidence: "a.ts:1"}], findings: []}'; }
main_moves() { echo "$RANDOM" > "$T/app/${1:-other}"; app add -A; app commit -qm moved; app push -q origin main; }

echo "# start"
pr 1
out=$(start 1)
check "it makes a checkout of the PR's branch and leaves the main one clean" '[ "$(jq -r .dir <<<"$out")" = "$(wt 1)" ] && [ "$(jq .new <<<"$out")" = true ] && [ -z "$(app status --porcelain)" ]'
check "a session that died before the app setup is told to do it" '[ "$(start 1 | jq .new)" = true ]'
check "the ask holds the merge until a round is clean" '! asks check merge org/app#1 --dir $T/app >/dev/null'
for case in '{"state":"MERGED"}' '{"isCrossRepository":true}' '{"headRefName":"main"}'; do
  echo "$case" > "$T/pr/2"
  check "it refuses $case" 'grep -q "^stop: " <<<"$(start 2)" && [ ! -e $SDLC_KIT_HOME/land/org_app_2.json ]'
done
pr 3; rule=$(jq -cn '{words: "never push b3", kind: "prohibition", actions: ["push"], targets: ["org/app@b3"]}' | asks add --dir "$T/app")
check "it refuses a branch the asks forbid pushing" 'grep -q "do not allow a push" <<<"$(start 3)"'

pr 30; app branch -q b30 origin/b30; app checkout -q b30
mkdir -p "$T/app/a dir"; touch "$T/app/.DS_Store" "$T/app/a dir/.DS_Store" "$T/app/Thumbs.db"
check "untracked system files do not hold it up, nor make it dirty" '[ "$(start 30 | jq -c "[.dirty, .next]")" = "[false,\"review\"]" ]'
echo x > "$T/app/a dir/notes.txt"; echo y >> "$T/app/shared"; rm "$SDLC_KIT_HOME/land/org_app_30.json"
check "any other file does, by name, and only that" 'grep -qx "stop: uncommitted files in $T/app: shared, \"a dir/notes.txt\"" <<<"$(start 30)"'
rm -r "$T/app/a dir"; app checkout -q shared; git -C "$T/app" add -f .DS_Store
check "a system file that git tracks still counts" 'grep -q "^stop: uncommitted files in .*: .DS_Store$" <<<"$(start 30)"'
app rm -q --cached .DS_Store; rm "$T/app/.DS_Store" "$T/app/Thumbs.db"; app checkout -q main

echo "# rounds"
round() { land round "$1"; }
check "a round without a recorded review is refused" 'found </dev/null | round 1; [ $? = 2 ]'
reviewed 1
check "low findings alone are clean" '[ "$(bug typo low | found | round 1)" = clean ]'
pr 4; start 4 >/dev/null; reviewed 4
out=$(bug "loses data" | found | round 4); code=$?
check "a medium one has to be fixed, and gets an id" '[ $code = 1 ] && grep -q "^fix$" <<<"$out" && grep -q "\"id\":\"F1\"" <<<"$out"'
fix 4; reviewed 4
check "leaving it out of the next round is not a fix" 'found </dev/null | round 4; [ $? = 2 ] && grep -q "no verdict for F1" $T/err'
check "starting again goes on with the same count" '[ "$(start 4 | jq -c "[.round, (.open | length)]")" = "[1,1]" ]'
verdict F1 open | round 4 >/dev/null
fix 4; reviewed 4
check "after two fixes it stops" 'grep -q "^stop: still there after 2 fixes: loses data" <<<"$(verdict F1 open | round 4)"'
fix 4; reviewed 4
check "and stays stopped" 'grep -q "^stop: still there" <<<"$(verdict F1 resolved | round 4)"'
check "the report says how to merge it anyway" 'grep -q "asks.sh withdraw A[0-9]* " <<<"$(land report)"'
check "a new start counts from zero" '[ "$(start 4 | jq .round)" = 0 ]'
bug x | found | round 4 >/dev/null
check "a session that died before the fix goes on with the fix" '[ "$(start 4 | jq -r .next)" = fix ]'
check "a round without a new commit asks for the fix again, uncounted" 'grep -q "^fix$" <<<"$(verdict F1 resolved | round 4)" && [ "$(start 4 | jq .round)" = 1 ]'
check "what that review found besides is kept" 'grep -q "found late" <<<"$(jq -cn --argjson f "$(bug "found late")" "{earlier: [{id: \"F1\", verdict: \"open\", evidence: \"x\"}], findings: [\$f]}" | round 4)"'
both='{"earlier":[{"id":"F1","verdict":"open","evidence":"x"},{"id":"F2","verdict":"open","evidence":"x"}],"findings":[]}'
check "but not for ever" 'grep -q "^stop: no fix was committed" <<<"$(round 4 <<<"$both")"'
pr 5; start 5 >/dev/null
for n in 1 2 3 4; do reviewed 5; jq -cn --argjson f "$(bug "new $n")" --argjson n $n '{earlier: (if $n > 1 then [{id: "F\($n - 1)", verdict: "resolved", evidence: "x"}] else [] end), findings: [$f]}' | round 5 >/dev/null; fix 5; done
reviewed 5
check "five rounds with something new each time stop" 'grep -q "^stop: findings are still open after 5" <<<"$(jq -cn --argjson f "$(bug "new 5")" "{earlier: [{id: \"F4\", verdict: \"resolved\", evidence: \"x\"}], findings: [\$f]}" | round 5)"'

pr 7; start 7 >/dev/null; reviewed 7; bug x | found | round 7 >/dev/null
echo mended >> "$(wt 7)/f7"; git -C "$(wt 7)" commit -qam mended
check "a review of the PR is not one of a fix still to be pushed" '[ "$(start 7 | jq -r .next)" = push ] && grep -q "^push: " <<<"$(verdict F1 open | round 7)" && [ "$(start 7 | jq "[.round, .open[0].fixes] == [1, 0]")" = true ]'

echo "# the PR or its checkout changed meanwhile"
pr 8; start 8 >/dev/null
git clone -q "$T/remotes/org/app.git" "$T/mate" 2>/dev/null
mate() { git -C "$T/mate" fetch -q; git -C "$T/mate" checkout -q -B "b$1" "origin/b$1"; echo mate > "$T/mate/mate$1"; git -C "$T/mate" add -A; git -C "$T/mate" commit -qm mate; git -C "$T/mate" push -q origin "b$1"; }
mate 8
check "someone else's push comes in" 'land sync 8 >/dev/null && [ -f "$(wt 8)/mate8" ]'
mate 8b 2>/dev/null; echo more > "$(wt 8)/more"; git -C "$(wt 8)" add -A; git -C "$(wt 8)" commit -qm more; echo again >> "$T/mate/again"; git -C "$T/mate" checkout -q b8; git -C "$T/mate" add -A; git -C "$T/mate" commit -qm again; git -C "$T/mate" push -q origin b8
check "both sides moved: it stops" 'grep -q "^stop: .*each have commits" <<<"$(land sync 8)"'
pr 9; app branch -q b9 origin/b9; app checkout -q b9; start 9 >/dev/null; app checkout -q -b next
check "a checkout on another branch is refused" 'grep -q "^stop: .*no longer on b9" <<<"$(land sync 9)" && grep -q "^stop: " <<<"$(start 9)"'
app checkout -q main
pr 10; start 10 >/dev/null; asks withdraw "$(jq -r .ask $SDLC_KIT_HOME/land/org_app_10.json)" --evidence "leave it" --dir "$T/app" >/dev/null
check "an ask the user took back stops it" 'grep -q "^stop: the ask to merge it was withdrawn" <<<"$(land gate 10)"'
rm -rf "$(wt 10)"
check "a checkout deleted by hand is made again" '[ "$(start 10 | jq .new)" = true ]'
pr 31; start 31 >/dev/null; asked=$(jq -r .ask "$SDLC_KIT_HOME/land/org_app_31.json"); ledger="$SDLC_KIT_HOME/asks/default.json"
jq --arg id "$asked" '.asks |= map(if .id == $id then .status = "settled" else . end)' "$ledger" > "$T/settled" && cp "$T/settled" "$ledger"
check "an ask settled while the PR was closed is taken up again, not doubled" 'start 31 >/dev/null; start 31 >/dev/null; [ "$(jq -r .ask $SDLC_KIT_HOME/land/org_app_31.json)" = "$asked" ] && [ "$(jq -r --arg id "$asked" ".asks[] | select(.id == \$id).status" $ledger)" = open ]'
pr 11; app branch -q b11 origin/b11; app checkout -q b11; app commit -q --allow-empty -m ahead; app checkout -q main
check "a refused start leaves no checkout behind" 'grep -q "^stop: .*not on the PR" <<<"$(start 11)" && [ ! -d "$(wt 11)" ]'

pr 13; app worktree add -q -b b13 "$T/mine13" origin/b13; git -C "$T/mate" fetch -q; git -C "$T/mate" checkout -q -B b13 origin/b13
mkdir "$T/mate/bad"; echo '{' > "$T/mate/bad/package.json"; echo '{' > "$T/mate/bad/package-lock.json"; git -C "$T/mate" add -A; git -C "$T/mate" commit -qm lock; git -C "$T/mate" push -q origin b13
start 13 >/dev/null
check "a checkout that was behind gets its dependencies too" 'grep -q "^checks: dependencies" <<<"$(land sync 13)"'
jq -cn '{words: "never push b13", kind: "prohibition", actions: ["push"], targets: ["org/app@b13"]}' | asks add --dir "$T/app" >/dev/null
check "a push forbidden meanwhile stops it" 'grep -q "^stop: .*do not allow a push" <<<"$(start 13)"'

echo "# before the merge"
check "a clean PR is ready once its own checks pass, and the ask is met there" 'grep -q "^ready $(git -C $(wt 1) rev-parse HEAD)$" <<<"$(land gate 1)" && asks check merge org/app#1 --sha "$(git -C $(wt 1) rev-parse HEAD)" --dir $T/app >/dev/null'
reviewed 1; bug late | found | round 1 >/dev/null
check "a later round with a finding takes that back" '! asks check merge org/app#1 --sha "$(git -C $(wt 1) rev-parse HEAD)" --dir $T/app >/dev/null'
fix 1; reviewed 1; verdict F1 resolved | round 1 >/dev/null
main_moves
echo half > "$(wt 1)/half"
check "a fix left half made is reported" '[ "$(start 1 | jq -c "[.next, .dirty]")" = "[\"merge\",true]" ]'
rm "$(wt 1)/half"
check "a base that moved has to come in first" 'grep -q "^sync: main has moved" <<<"$(land gate 1)"'
check "sync brings it in" 'grep -q "^synced " <<<"$(land sync 1)"'
check "and it has to be pushed" 'grep -q "^push: .*not on the PR" <<<"$(land gate 1)"'
check "a session that died before the push goes on" '[ "$(start 1 | jq -r .next)" = push ] && grep -q "^synced " <<<"$(land sync 1)"'
git -C "$(wt 1)" push -q origin HEAD:b1
check "an unchanged diff keeps its clean round" 'grep -q "^ready " <<<"$(land gate 1)"'
fix 1
check "any other commit needs a new round" 'grep -q "^review: " <<<"$(land gate 1)" && ! asks check merge org/app#1 --sha "$(git -C $(wt 1) rev-parse HEAD)" --dir $T/app >/dev/null'
reviewed 1; found </dev/null | round 1 >/dev/null
main_moves broken; land sync 1 >/dev/null; git -C "$(wt 1)" push -q origin HEAD:b1
bash "$PLUGIN/skills/deliver/full-run.sh" run "$T/app" 'touch "$T/held"; while [ ! -e "$T/free" ]; do sleep 0.1; done' &
for _ in $(seq 100); do [ ! -e "$T/held" ] || break; sleep 0.1; done
check "another full test run on this machine is waited for, not a failure" 'grep -q "^retry: .*another full test run" <<<"$(SDLC_FULL_RUN_WAIT=0 land gate 1)"'
touch "$T/free"; wait
check "failing checks send it back" 'grep -q "^checks: .*test" <<<"$(land gate 1)"'
app rm -q broken; app commit -qm unbreak; app push -q origin main
pr 40; start 40 >/dev/null; reviewed 40; found </dev/null | round 40 >/dev/null; land sync 40 >/dev/null; git -C "$(wt 40)" push -q origin HEAD:b40
git -C "$(wt 40)" update-ref refs/sdlc-deps/b40 "$(git -C "$(wt 40)" rev-parse origin/main)"; git -C "$(wt 40)" checkout -q --detach origin/main
check "a sorting of failed tests that died on the base has to be cleaned up first" 'grep -q "^sync: the dependencies" <<<"$(land gate 40)" && [ "$(git -C "$(wt 40)" symbolic-ref --short HEAD)" = b40 ]'
check "which sync does" 'land sync 40 >/dev/null && ! git -C "$(wt 40)" rev-parse -q --verify refs/sdlc-deps/b40 >/dev/null && grep -q "^ready " <<<"$(land gate 40)"'
pr 6; start 6 >/dev/null; reviewed 6; found </dev/null | round 6 >/dev/null
echo theirs > "$T/app/f6"; app add -A; app commit -qm clash; app push -q origin main
check "a conflict names the files and stays open to be resolved" 'grep -q "^conflict: f6" <<<"$(land sync 6)" && grep -q "^conflict: f6" <<<"$(land sync 6)" && [ "$(start 6 | jq -r .next)" = conflict ]'
git -C "$(wt 6)" checkout -q --ours f6; git -C "$(wt 6)" add f6
check "resolved is not committed yet" 'grep -q "^conflict: resolved" <<<"$(land sync 6)"'
pr 12; start 12 >/dev/null; reviewed 12; found </dev/null | round 12 >/dev/null
mkdir "$T/app/bad"; echo '{' > "$T/app/bad/package.json"; echo '{' > "$T/app/bad/package-lock.json"; app add -A; app commit -qm lock; app push -q origin main
check "dependencies that did not install are tried again" 'grep -q "^checks: dependencies" <<<"$(land sync 12)" && grep -q "^checks: dependencies" <<<"$(land sync 12)"'
app rm -rq bad; app commit -qm unlock; app push -q origin main
for _ in 1 2 3 4 5 6; do git -C "$(wt 6)" merge --abort 2>/dev/null; land sync 6 >"$T/last"; done
check "sent back too often, it stops" 'grep -q "^stop: it was sent back more than 5 times" $T/last'

echo "# after the merge"
check "an open PR is not finished" '! land finish 1 >/dev/null'
echo '{"state":"MERGED"}' > "$T/pr/1"
check "a session that died after the merge is told so" 'grep -q "^merged: " <<<"$(land gate 1)" && grep -q "^merged: " <<<"$(start 1)"'
ask=$(jq -r .ask "$SDLC_KIT_HOME/land/org_app_1.json"); rm -rf "$(wt 1)"
check "a merged one closes its ask, also without its checkout" 'land finish 1 >/dev/null && ! asks list --json --dir $T/app | jq -e --arg id "$ask" "any(.[]; .id == \$id)" >/dev/null'
check "and the report still has its low findings" 'land report | grep -A9 "^#1 merged" | grep -q "low a.ts:1 typo"'
echo '{"state":"MERGED"}' > "$T/pr/12"
mv "$(wt 12)" "$T/aside"
check "merged is seen without the checkout too" 'grep -q "^merged: " <<<"$(start 12)"'
mv "$T/aside" "$(wt 12)"
check "the checkout goes" 'land finish 12 >/dev/null && [ ! -d $(wt 12) ]'

echo "# starting is safe to interrupt and to repeat"
stop_it() { jq '.stop = "too many rounds"' "$SDLC_KIT_HOME/land/org_app_$1.json" > "$T/s" && cp "$T/s" "$SDLC_KIT_HOME/land/org_app_$1.json"; }
state_of() { jq -r "$2" "$SDLC_KIT_HOME/land/org_app_$1.json"; }
die_during_add() {
  printf '#!/bin/sh\nkill -9 "$(ps -o ppid= -p $PPID | tr -d " ")" $PPID\n' > "$T/hooks/post-checkout"; chmod +x "$T/hooks/post-checkout"
  app config core.hooksPath "$T/hooks"
  bash -c 'bash "$0" start "$1" "$2" words; exit 0' "$PLUGIN/skills/release/land.sh" "$T/app" "$1" >/dev/null 2>&1
  app config --unset core.hooksPath
}
mkdir -p "$T/hooks"
pr 18; die_during_add 18
check "a start that died is no stop, and has to be done again" '[ "$(state_of 18 .starting)" = true ] && ! grep -q "^#18 stopped" <<<"$(land report)" && grep -q "^stop: land.sh start" <<<"$(land gate 18)"'
check "which sets it up as new" '[ "$(start 18 | jq -c "[.next, .new]")" = "[\"review\",true]" ] && [ "$(state_of 18 .made)" = true ]'
start 18 >/dev/null; stop_it 18; app worktree remove "$(wt 18)"; die_during_add 18
check "a stopped one that dies while it starts over is not reported as stopped" 'out=$(land report) && grep -q "^#18 not started" <<<"$out" && ! grep -q "^#18 stopped" <<<"$out" && ! grep -A3 "^#18" <<<"$out" | grep -q "to merge it anyway"'
mkdir -p "$T/app/.claude/worktrees/b22"; pr 22
check "an empty folder is no obstacle" '[ "$(start 22 | jq -r .next)" = review ]'
start 22 >/dev/null; stop_it 22; rm -rf "$(wt 22)"; mkdir "$(wt 22)"; before=$(app rev-parse main)
check "nor one git still knows as the checkout, and main stays where it was" '[ "$(start 22 | jq -r .next)" = review ] && [ "$(app rev-parse main)" = "$before" ] && [ "$(git -C "$(wt 22)" rev-parse --abbrev-ref HEAD)" = b22 ]'
pr 24; app worktree add -q --detach "$T/app/.claude/worktrees/b24"; mv "$T/app/.claude/worktrees/b24" "$T/away"; start 24 >/dev/null 2>&1; mv "$T/away" "$T/app/.claude/worktrees/b24"
check "a checkout of somebody else that is away for the moment stays known to git" 'git -C "$T/app/.claude/worktrees/b24" rev-parse HEAD >/dev/null'
pr 25; git init -q -b main "$T/super"; git -C "$T/super" -c protocol.file.allow=always submodule add -q "$(app remote get-url origin)" sub; git -C "$T/super/sub" checkout -q b25
check "a branch checked out in a submodule is used there" '[ "$(bash "$PLUGIN/skills/release/land.sh" start "$T/super/sub" 25 words | jq -r .dir)" = "$T/super/sub" ]'
pr 23; start 23 >/dev/null; land report >/dev/null; f="$SDLC_KIT_HOME/land/org_app_23.json"; jq '.starting = true' "$f" > "$T/s" && cp "$T/s" "$f"
echo wip > "$(wt 23)/wip"; app worktree lock --reason mine "$(wt 23)"; start 23 >/dev/null 2>&1
check "a checkout the user locked is not taken away" '[ -f "$(wt 23)/wip" ]'
pr 19; app branch -q b19 origin/b19; app worktree add -q "$T/t19" b19; echo wip > "$T/t19/wip"; git -C "$T/t19" add -A; git -C "$T/t19" commit -qm wip; app worktree remove "$T/t19"
die_during_add 19
check "it does not take the user's own unpushed commits for its own" 'grep -q "^stop: .*commits that are not on the PR" <<<"$(start 19)"'
pr 20; start 20 >/dev/null; app worktree lock --reason initializing "$(wt 20)"; rm "$(wt 20)/f20"
jq '.starting = true' "$SDLC_KIT_HOME/land/org_app_20.json" > "$T/s" && cp "$T/s" "$SDLC_KIT_HOME/land/org_app_20.json"
check "a checkout cut off halfway is made again" '[ "$(start 20 | jq -r .next)" = review ] && [ -f "$(wt 20)/f20" ]'
pr 21; printf '#!/bin/sh\nexit 1\n' > "$T/hooks/post-checkout"; app config core.hooksPath "$T/hooks"; start 21 > "$T/out"; app config --unset core.hooksPath
check "a checkout git calls failed is not left behind" 'grep -q "^stop: cannot check out" "$T/out" && [ ! -e "$(wt 21)" ]'
pr 14
for call in "pr view" "api"; do
  echo "$call" > "$T/down"
  check "GitHub not answering a first start ($call) is no stop" 'grep -q "^retry: " <<<"$(start 14)"'
done
app worktree add -q --detach "$T/ext"; mv "$T/ext" "$T/away"
start 14 >/dev/null
mv "$T/away" "$T/ext"
check "a worktree whose folder is away for a while stays registered" 'git -C "$T/ext" status >/dev/null 2>&1'
echo "pr view" > "$T/down"
check "nor is it a stop later" 'grep -q "^retry: " <<<"$(land gate 14)" && [ "$(state_of 14 .stop)" = null ]'
reviewed 14; found </dev/null | round 14 >/dev/null; main_moves; land sync 14 >/dev/null; stop_it 14
check "a stopped PR starts over from the base merge it had not pushed" '[ "$(start 14 | jq -c "[.round, .next]")" = "[0,\"push\"]" ]'
pr 15; start 15 >/dev/null; reviewed 15; found </dev/null | round 15 >/dev/null; main_moves f15; land sync 15 >/dev/null; stop_it 15
check "and from an unfinished one" '[ "$(start 15 | jq -r .next)" = conflict ]'
pr 16; app worktree add -q -b b16 "$T/mine16" origin/b16
GIT_SEQUENCE_EDITOR='sed -i.bak s/^pick/edit/' git -C "$T/mine16" rebase -q -i HEAD~1 2>/dev/null
check "a branch in the middle of a rebase elsewhere is left alone" 'grep -q "^stop: cannot check out" <<<"$(start 16)" && [ ! -e "$(wt 16)" ] && [ ! -e $SDLC_KIT_HOME/land/org_app_16.json ]'
pr 17; start 17 >/dev/null; reviewed 17; bug "keep me" | found | round 17 >/dev/null; stop_it 17; rm -rf "$(wt 17)"
git -C "$T/app" worktree prune; app worktree add -q -b mine "$(wt 17)"
check "a refused start keeps what was known" 'grep -q "^stop: cannot check out" <<<"$(start 17)" && [ "$(state_of 17 ".findings[0].issue")" = "keep me" ] && [ "$(state_of 17 .stop)" = "too many rounds" ]'
echo '{"state":"MERGED"}' > "$T/pr/17"
check "another branch's folder is never removed" 'grep -q "^kept " <<<"$(land finish 17)" && [ -d "$(wt 17)" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
