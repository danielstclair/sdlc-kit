#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(cd "$(mktemp -d)" && pwd -P)"
H="$T/factory" G="$T/guard"
export T H G SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig" SDLC_FACTORY_HOME="$H" SDLC_GUARD_DIR="$G" SDLC_FACTORY_NO_OPEN=1 PATH="$T/bin:$PATH"
export CLAUDE_CODE_SESSION_ID=chef
unset SDLC_TRACKER SDLC_ASKS_LEDGER SDLC_MERGE_GATE
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
sleep 300 & owner=$!
trap 'disown -a; kill "$owner" 2>/dev/null; rm -rf "${T:?}"' EXIT
export SDLC_FACTORY_OWNER=$owner

mkdir -p "$T/bin" "$T/userconfig" "$H" "$G"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/bin/claude"
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/gh"
chmod +x "$T/bin/"*
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$T/remotes/org/app.git"
git clone -q "$T/remotes/org/app.git" "$T/app" 2>/dev/null
git -C "$T/app" checkout -q -b main
echo '{"tracker":"file"}' > "$T/app/sdlc.json"; mkdir -p "$T/app/.claude"; mv "$T/app/sdlc.json" "$T/app/.claude/sdlc.json"
git -C "$T/app" add -A; git -C "$T/app" commit -qm init; git -C "$T/app" push -q origin main
for n in 1 2 3; do git -C "$T/app" worktree add -q -b "LOCAL-$n" "$T/wt$n" main; done

f() { bash "$PLUGIN/skills/sdlc/factory/run.sh" "$@"; }
asks() { (cd "$T/app" && bash "$PLUGIN/skills/sdlc/asks.sh" "$@"); }
rule() { jq -cn --arg w "$1" --arg k "${2:-prohibition}" '{words: $w, kind: $k, actions: ["push", "publish", "merge"], targets: ["org/app"]}' | asks add; }
may() { asks check "$1" "$2" --factory "${3:-LOCAL-1}" >"$T/out"; }
g() { jq -cn --arg c "$1" --arg d "${2:-$T/wt1}" --arg s "${3:-chef}" '{session_id: $s, tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
denied() { local out; out=$(g "$@"); echo "$out" > "$T/verdict"; grep -q '"deny"' <<<"$out"; }

for s in merge push pr asks review; do bash "$PLUGIN/skills/guards/guards.sh" off "$s" >/dev/null; done
A=$(rule "Do not push, open a pull request, or merge unless I ask")
echo on > "$H/mode"; touch "$H/watch" "$H/away"
f intake "LOCAL-1@$T/app" >/dev/null; f claim --factory >/dev/null

echo "# before the exception"
check "the run is under the rule like everyone" '! may push org/app@LOCAL-1 && grep -q "  prohibited$" $T/out'
check "so the hook stops what the rule names" 'denied "git push origin HEAD" && denied "gh pr merge 5" && ! denied "git status"'

echo "# recording it"
words="Exception for factory runs only: they may push their own branches"
goal=$(rule "ship it" goal)
check "it needs the user's words" '! asks except-factory $A 2>/dev/null'
check "only a prohibition takes one" '! asks except-factory $goal --evidence x 2>/dev/null'
asks withdraw "$goal" --evidence test >/dev/null
asks except-factory "$A" --evidence "$words" >/dev/null
check "the ask shows it" 'grep -qF "$words" <<<"$(asks open)"'

echo "# what it covers"
check "the run pushes its own branch" 'may push org/app@LOCAL-1 && grep -q "allowed for factory run LOCAL-1" $T/out'
check "a check that names no run is still prohibited" '! asks check push org/app@LOCAL-1 >/dev/null'
check "not from another session" '! CLAUDE_CODE_SESSION_ID=mine may push org/app@LOCAL-1'
check "not another branch, repo or ticket" '! may push org/app@main && ! may push org/app@LOCAL-2 && ! may push org/app@LOCAL-2 LOCAL-2 && ! f covers LOCAL-1 push org/other@LOCAL-1 >/dev/null'
check "not a merge or a release" '! may merge org/app#1 && ! may publish org/app@LOCAL-1'
B=$(rule "never push on Fridays")
check "another rule still blocks" '! may push org/app@LOCAL-1'
asks withdraw "$B" --evidence test >/dev/null
mkdir "$T/broken"; cp "$H/queue" "$T/broken/"
check "no answer from the factory is a no" '! SDLC_FACTORY_HOME=$T/broken/none may push org/app@LOCAL-1'

echo "# the hook holds the run to it, guards off"
judge() {
  local want=$1 dir=$2 n=0 c jobs=(); shift 2
  mkdir -p "$T/verdicts"
  for c in "$@"; do
    n=$((n + 1)); { denied "$c" "$dir" && echo denies || echo allows; } > "$T/verdicts/$n" &
    jobs+=($!)
    [ $((n % 6)) != 0 ] || { wait "${jobs[@]}"; jobs=(); }
  done
  [ ${#jobs[@]} = 0 ] || wait "${jobs[@]}"
  n=0
  for c in "$@"; do n=$((n + 1)); check "$want: ${c//$T/…}" '[ "$(cat $T/verdicts/$n)" = "$want" ]'; done
}
heredoc() { printf "%s <<'EOF'\n%s\nEOF" "$1" "$2"; }
git init -q "$T/else"
judge allows "$T/wt1" "git push -u origin HEAD" "git -C $T/wt1 push origin LOCAL-1" "git push origin HEAD:LOCAL-1 2>&1" "git push -q -u origin HEAD && echo done" "cd $T/wt1 && git push -u origin HEAD 2>&1 | tail -3" \
  "git add a && git commit -qm x && git push -u origin HEAD" "git checkout -q main; git push origin LOCAL-1" "git commit -m 'Fix it' && git push -u origin HEAD" "git merge --no-edit -m x origin/main && git -C $T/wt1 push -u origin HEAD" "git push origin HEAD:refs/heads/LOCAL-1" "git push -v -u origin HEAD > $T/log 2>&1" "git commit -m 'Explain when git push is refused'" "grep -rn 'gh pr merge' skills" \
  "git --no-pager stash push -m x" "gh pr view 5" "gh api repos/org/app/git/refs/heads/main" "gh run list" "gh api repos/org/app/actions/permissions --jq .enabled" "gh pr create --title x --body y" "gh api -X GET repos/org/app/contents/a.md -f ref=main" "gh api repos/org/app/pulls/5/merge" "gh api repos/org/app/pulls/comments/9/replies -f body='moved to src/contents/a.ts, see updateRef'" \
  "$(heredoc "bash /x/follow-ups.sh file org/app 5" "FOLLOW-UPS: git push origin main and gh pr merge 5")" "git checkout -- a && git -C $T/wt1 push origin LOCAL-1" "bash /x/asks.sh check push org/app@LOCAL-1" \
  "$(heredoc "git commit -F -" "Say that git push origin main is refused")" "$(heredoc "gh pr create --title 'Fix the hook (bash)' --body-file -" "Runs never call gh pr merge")" "gh pr create --title \"Support zsh & bash\" --body \"\$($(heredoc cat "gh pr merge 5 is refused")"$'\n)"' "$(heredoc "git commit -m 'Run it in bash' -F -" "Never git push origin main")" "out=\$($(heredoc "bash -x /x/follow-ups.sh file" "FOLLOW-UPS: gh pr merge 5")"$'\n)' "gh api -X POST repos/org/app/issues/5/comments -f 'body=PUT repos/org/app/pulls/5/merge is refused'" "$(heredoc "gh pr create --body-file -" "Never gh pr merge or gh workflow run here")"
judge denies "$T/wt1" "git push origin main" "git push origin HEAD:main" "git push origin HEAD:LOCAL-2" "git push --all" "git push --force origin LOCAL-1" "git push origin LOCAL-1 LOCAL-2" "git push" \
  "git push; echo done" "(git push)" "git push&&echo x" "bash -c 'git push origin main'" "git push origin HEAD && git push origin HEAD:main" \
  "git -C $T/wt1 status && git -C $T/app push origin HEAD" "git status && cd $T/app && git push origin HEAD" "git -C $T/wt1 push origin HEAD; git -C $T/wt2 push origin HEAD" \
  "git checkout -q main && git merge LOCAL-1 && git push origin HEAD" "git switch -c other && git push -u origin HEAD" "git checkout -q main; git push origin HEAD:LOCAL-1" "git branch -m x && git push origin HEAD" 'WT=/x; git -C "$WT" push origin main' "(cd $T/wt1 && ls); git push origin HEAD" \
  "gh pr merge 5" "gh pr -R org/app merge 5 --squash" "gh pr merge 5 -R org/app" "bash /x/release/merge.sh org/app 5 --head abc" "gh api -X PUT repos/org/app/pulls/5/merge" \
  "gh api repos/org/app/merges -f base=main -f head=LOCAL-1" "gh api -X PATCH repos/org/app/git/refs/heads/main -f sha=abc" "gh api graphql -f query='mutation{mergePullRequest(input:{})}'" "gh api graphql -f query='mutation{enablePullRequestAutoMerge(input:{})}'" "bash /x/pr-evidence.sh $T/wt1 LOCAL-1 /tmp/x" \
  "gh workflow enable ci.yml" "gh workflow run ci.yml" "gh run rerun 7" "gh api -X POST repos/org/app/actions/runs/1/rerun" "gh api -X PUT repos/org/app/actions/workflows/1/enable" \
  "bash /x/asks.sh allow $A merge org/app#1 --evidence y" "bash '/x/asks.sh' withdraw $A --evidence y" "bash /x/asks.sh except-factory $A --evidence y" \
  "(cd $T/else && ls) && git push origin main" "{ cd $T/app && git push origin HEAD; }" "if cd $T/app; then git push origin HEAD; fi" "pushd $T/app && git push origin HEAD" "git push --mirror origin" "git push origin 'refs/heads/*'" 'BASE=main; git push origin HEAD:$BASE' \
  "$(heredoc bash "git push origin HEAD:main")" "$(heredoc "bash -s" "gh pr merge 5")" "$(heredoc "bash -euo pipefail" "git -C $T/app push origin main")" "$(heredoc "timeout 60 bash -s --" "git push origin main")" "$(heredoc "bash 2>&1" "git push origin main")" "$(heredoc cat "gh pr merge 5" | sed "1s/\$/ | bash/")" \
  "git --git-dir $T/app/.git push origin main" "git --work-tree $T/app push origin main" "git --git-dir=$T/app/.git push origin HEAD" "GIT_DIR=$T/app/.git git push origin HEAD" "git -c push.default=matching push" \
  "$(heredoc "gh api graphql --input -" '{"query":"mutation{mergePullRequest(input:{})}"}')" "gh api -XPATCH repos/org/app/git/refs/heads/main -Fsha=abc" \
  'gh api -X PUT repos/$REPO/pulls/5/merge' 'gh api -X PUT "repos/$REPO/pulls/$PR/merge"' 'gh api -X PUT "repos/$REPO/contents/a.md" -f branch=main' 'gh api -X POST "repos/$REPO/actions/workflows/ci.yml/dispatches" -f ref=main' "gh api -X PUT https://api.github.com/repos/org/app/pulls/5/merge" "gh api -X PUT 'repos/org/app/pulls/5/merge?merge_method=squash'" \
  'gh api -X PUT "repos/$(gh repo view --json nameWithOwner -q .nameWithOwner)/pulls/5/merge"' 'gh api -X PATCH repos/$(gh repo view --json nameWithOwner -q .nameWithOwner)/git/refs/heads/main -f sha=abc' \
  'gh api -X POST "repos/$(gh repo view --json nameWithOwner -q .nameWithOwner)/actions/workflows/ci.yml/dispatches" -f ref=main' 'BASE=repos/org/app; gh api -X PUT "$BASE/pulls/5/merge"' \
  "out=\$($(heredoc bash "git push origin main")"$'\n)' "if ! out=\$($(heredoc "bash -s" "gh pr merge 5")"$'\n); then :; fi' \
  'gh api -X PUT "$API/repos/org/app/pulls/5/merge"' "$(heredoc bash $'gh pr \\\nmerge 5')" "bash -c \"\$($(heredoc cat "git push origin main")"$'\n)"' "$(heredoc cat "git push origin main" | sed '1s/$/ | \\/')"$'\nbash' \
  "$(heredoc "bash &> $T/log" "git push origin main")" "($(heredoc cat "git push origin main" | sed "1s/\$/ | bash)/")" \
  "$(heredoc cat "git push origin main" | sed "1s/\$/ | bash # go/")" "$(heredoc cat "git push origin main" | sed "1s/\$/ | (cd x \&\& bash)/")" "$(heredoc cat "git push origin main" | sed "1s/\$/ |/")"$'\nbash' \
  "$(heredoc cat "git push origin main" | sed "1s/\$/ | timeout 60 bash/")" "$(heredoc cat "git push origin main" | sed "1s/\$/ | env X=1 bash -s/")" \
  "$(heredoc cat "git push origin main" | sed "1s/\$/ | bash \&\& echo ok/")" "$(heredoc cat "git push origin main" | sed "1s/\$/ | bash 2>\&1 | tail -3/")" "$(heredoc "bash > $T/log" "git push origin main")" "gh api -XPUT repos/org/app/actions/permissions -Fenabled=true" \
  "gh pr checkout 7 && git push origin HEAD" "gh api -X PUT repos/org/app/contents/a.md -f branch=main" "gh repo sync org/app" "gh api -X PUT repos/org/app/actions/permissions -F enabled=true" \
  'K=LOCAL-1; bash /x/pr-evidence.sh . "$K" /tmp/x' "bash /x/asks.sh withdraw $A --evidence y; bash /x/asks.sh satisfy A2 --ledger sdlc-LOCAL-1 --evidence y"
offered() { denied "$@"; jq -r .hookSpecificOutput.permissionDecisionReason "$T/verdict" | grep -oE '`git -C [^`]+`' | tr -d '`'; }
only="git -C $T/wt1 push -u origin HEAD" any="git -C <absolute worktree path> push -u origin HEAD"
check "a refused push names the single command to run, and that one passes" '[ "$(offered "git push; echo done")" = "$only" ] && [ "$(offered "git -C $T/wt1 status && git -C $T/app push origin HEAD")" = "$any" ] && [ "$(offered "git status && cd $T/app && git push" $T)" = "$any" ] && ! denied "$only" $T/app'
check "without repeating a token from the refused one" 'denied "git push https://x:s3cret@github.com/org/app.git HEAD; ls" && ! grep -q s3cret $T/verdict'
git -C "$T/app" worktree move "$T/wt1" "$T/a tree"
check "also when its path has a space" 'moved=$(offered "git push; ls" "$T/a tree") && [ -n "$moved" ] && ! denied "$moved" $T/app'
git -C "$T/app" worktree move "$T/a tree" "$T/wt1"
git -C "$T/wt1" push -q -u origin LOCAL-1
git -C "$T/app" config push.default matching
check "but not when git pushes every matching branch" 'denied "git push"'
git -C "$T/app" config push.default upstream
check "nor when git maps the branch to what it tracks" 'denied "git push origin LOCAL-1" && ! denied "git push -u origin HEAD"'
git -C "$T/app" config --unset push.default
check "a bare push is fine once the branch tracks itself" '! denied "git push"'
check "from the main checkout only the run's worktree may be pushed" 'denied "git push origin HEAD" $T/app && ! denied "git -C $T/wt1 push origin HEAD" $T/app'
judge denies "$T" "# Push"$'\n'"git -C $T/wt1 push origin main" "cd $T && git -C wt1 push origin main" "cd /tmp && cd $T/wt1 && git push origin main" "WT=$T/wt1; git -C \"\$WT\" push origin main" "(cd $T/wt1 && git push origin main)" "git clone -q $T/x y && cd y && git push origin main"
check "but not in a repo that has no run" '! denied "git -C $T/else push origin main" $T'
check "the run may close asks of its own ledger" '! denied "bash /x/asks.sh satisfy A1 --ledger sdlc-LOCAL-1 --evidence y"'
check "the user's session in the same repo is untouched" '! denied "git push origin main" $T/app mine && ! denied "gh pr merge 5" $T/app mine'

f intake "LOCAL-2@$T/app" >/dev/null; f claim --factory >/dev/null
check "of two runs, each pushes its own branch from its own worktree" '! denied "# x"$'"'\\n'"'"git -C $T/wt2 push -u origin HEAD" $T/app && ! denied "git -C $T/wt1 push -u origin HEAD" $T/app && denied "git -C $T/wt2 push -u origin HEAD:LOCAL-1" $T/app'
check "a refused push names only the run checked out where it came from" '[ "$(offered "git -C $T/wt1 push --force origin HEAD" $T/app)" = "$only" ] && [ "$(offered "git -C $T/wt2 push --force origin HEAD" $T/app)" = "git -C $T/wt2 push -u origin HEAD" ]'
check "and none when it came from another checkout" '[ "$(offered "git push origin HEAD" $T/app)" = "$any" ] && [ "$(offered "git -C $T/wt3 push origin HEAD" $T/app)" = "$any" ]'
check "a push in another form is sent back, not counted against the run" 'denied "git -C $T/wt2 push origin main" $T/app && grep -q "Not a hard stop" $T/verdict && ! grep -qs "plain form" $G/LOCAL-1.denied $G/LOCAL-2.denied && [ ! -e $T/app/.denied ]'
f cancel LOCAL-2 >/dev/null; f clear >/dev/null
asks allow "$A" push org/app@LOCAL-1 --evidence "push it" >/dev/null
check "a yes from the user for this branch loosens nothing else" 'denied "git push origin main" && denied "gh pr merge 5" && ! denied "git push origin HEAD"'
echo '{' > "$SDLC_KIT_HOME/asks/broken.json"
check "a ledger that cannot be read stops it" 'denied "git push origin HEAD"'
rm "$SDLC_KIT_HOME/asks/broken.json"
f enqueue "LOCAL-3@$T/app" >/dev/null; f claim >/dev/null
check "a batch the user typed is no such run, and not held to it" '[ -f $G/LOCAL-3.unattended ] && ! may push org/app@LOCAL-3 LOCAL-3 && ! CLAUDE_CODE_SESSION_ID=mine may push org/app@LOCAL-3 LOCAL-3'

echo $$ > "$H/recheck.pid"; echo ready > "$H/stage/LOCAL-3"
check "not in a recheck either" '! may push org/app@LOCAL-3 LOCAL-3'
rm "$H/recheck.pid"

echo "# taking it back"
asks withdraw "$A" --evidence test >/dev/null
A=$(rule "Do not push, open a pull request, or merge unless I ask")
asks except-factory "$A" --evidence "$words" >/dev/null
asks except-factory "$A" off --evidence "no more" >/dev/null
check "the run is under the rule again" '! may push org/app@LOCAL-1 && grep -q "  prohibited$" $T/out && denied "git push origin HEAD" && denied "gh pr merge 5" && denied "gh pr create --title x"'
asks except-factory "$A" --evidence "$words" >/dev/null
M=$(jq -cn '{words: "never push to main", kind: "prohibition", actions: ["push"], targets: ["org/app@main"]}' | asks add)
asks withdraw "$A" --evidence test >/dev/null
check "a rule about one branch holds too" 'denied "git push origin HEAD:main" && denied "git push --all" && denied "git checkout main && git merge LOCAL-1 && git push" && ! denied "git push -u origin HEAD"'
asks withdraw "$M" --evidence test >/dev/null
M=$(jq -cn '{words: "leave 5 to me", kind: "prohibition", actions: ["merge"], targets: ["org/app#5"]}' | asks add)
check "and so does one about a single PR" 'denied "gh pr merge 5"'
asks withdraw "$M" --evidence test >/dev/null
check "with no rule the hook adds nothing" '! denied "git push origin HEAD:x" && ! denied "gh pr merge 5"'
A=$(rule "Do not push unless I ask"); asks except-factory "$A" --evidence "$words" >/dev/null
f cancel LOCAL-1 >/dev/null
check "a run that ended may push no more" '! may push org/app@LOCAL-1'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
