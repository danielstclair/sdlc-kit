#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
SW="$PLUGIN/skills/guards/guards.sh"
T="$(mktemp -d)"
export PLUGIN SW T SDLC_GUARD_DIR="$T/guard" SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$T/factory" PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_MERGE_GATE SDLC_ASKS_LEDGER
G="$SDLC_GUARD_DIR" K="$SDLC_KIT_HOME/guards" TAB=$'\t' NL=$'\n'
fails=0
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin" "$G" "$T/repo" "$T/away" "$T/norun" "$T/base"
for r in repo away norun base; do
  git -C "$T/$r" init -q -b main
  git -C "$T/$r" remote add origin https://github.com/example-org/demo-app.git
  git -C "$T/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
git -C "$T/repo" switch -q -c WEB-1
git -C "$T/away" switch -q -c team/x
touch "$G/WEB-1.unattended"
bash "$PLUGIN/skills/agent-team/away.sh" on x "$T/away" >/dev/null
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in "pr view"*) pwd -P > "$T/gh-cwd" ;; esac
echo "$*" >> "$T/gh-log"
case "$*" in
  "pr view"*|*pulls/*) echo '{"number":7,"url":"https://github.com/example-org/demo-app/pull/7","headRefOid":"aaa1","baseRefName":"main"}' ;;
  *branches/*) echo false ;;
  "api repos/example-org/demo-app --jq"*) echo main ;;
esac
STUB
chmod +x "$T/bin/gh"

payload() { jq -cn --arg c "$1" --arg d "$DIR" --arg s "${SID:-}" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d,session_id:$s}'; }
writes() { jq -cn --arg p "$1" --arg d "$DIR" '{tool_name:"Write",tool_input:{file_path:$p},cwd:$d}' | (cd "$DIR" && bash "$PLUGIN/skills/sdlc/guard.sh"); }
run() { payload "$1" | bash "$PLUGIN/skills/sdlc/guard.sh"; }
gate() { payload "$1" | bash "$PLUGIN/skills/sdlc/merge-gate.sh"; }
HOOK=run DIR="$T/repo"
denied() { if "$HOOK" "$2" | grep -q '"deny"'; then echo "ok    denied: $1"; else echo "FAIL  denied: $1"; fails=$((fails + 1)); fi; }
allowed() { if [ -z "$("$HOOK" "$2")" ]; then echo "ok    allowed: $1"; else echo "FAIL  allowed: $1"; fails=$((fails + 1)); fi; }

echo "# merge"
denied "plain merge" 'gh pr merge 12'
denied "gh flag before the subcommand" 'gh -R example-org/demo-app pr merge 12'
denied "gh flag between pr and merge" 'gh pr --repo example-org/demo-app merge 12'
denied "tab between words" "gh${TAB}pr${TAB}merge 12"
denied "quoted gh" '"gh" pr merge 12'
denied "line continuation" "gh pr \\${NL}  merge 12"
denied "env prefix" 'GH_TOKEN=x gh pr merge 12'
denied "after &&" "cd $T/repo && gh pr merge 12"
denied "after a cd out of the repo" 'cd /tmp && gh pr merge 12'
denied "after a cd into a repo with no run" "cd $T/norun && gh pr merge 12"
denied "after ;" 'true; gh pr merge 12'
denied "after a pipe" 'echo y | gh pr merge 12'
denied "subshell" '(gh pr merge 12)'
denied "command substitution" 'echo "$(gh pr merge 12)"'
denied "bash -c" "bash -c 'gh pr merge 12'"
denied "path to gh" '/opt/homebrew/bin/gh pr merge 12'
denied "API merge with tabs" "gh${TAB}api -X PUT repos/o/r/pulls/12/merge"
denied "after an ANSI-C quoted apostrophe" "echo \$'it\\'s done'; gh pr merge 12"
denied "ANSI-C quoted gh" "\$'gh' pr merge 12"
denied "bash -c with an ANSI-C string" "bash -c \$'gh pr merge 12'"
denied "redirect attached to merge" 'gh pr merge>log'
denied "&> attached to merge" 'gh pr merge&>log'
denied "here-string attached to merge" 'gh pr merge<<<y'
denied "after a newline in an ANSI-C string" "bash -c \$'set -e\\ngh pr merge 12'"
denied "after a quote that follows \$\$" "echo \$\$'\\'; gh pr merge 12 #'"
denied "after a comment line in an ANSI-C string" "bash -c \$'# x\\ngh pr merge 12'"
denied "after a comment line in a quoted string" "bash -c '# x${NL}gh pr merge 12'"
denied "after a comment line in a command substitution" "echo \"\$(# x${NL}gh pr merge 12)\""
denied "bash -ce" "bash -ce 'gh pr merge 12'"
denied "bash -Ec" "bash -Ec 'gh pr merge 12'"
denied "bash -c --" "bash -c -- 'gh pr merge 12'"
denied "a here-string to bash" "bash <<< 'gh pr merge 12'"
denied "an attached here-string to sh" "sh <<<'gh pr merge 12'"
denied "an echo piped into bash" "echo 'gh pr merge 12' | bash"
denied "a trap" "trap 'gh pr merge 12' EXIT"
denied "a command substitution in an unquoted heredoc" "cat <<EOF${NL}\$(gh pr merge 12)${NL}EOF"
denied "bash -c with a substitution after the merge" "bash -c 'gh pr merge 12; echo \$(date)'"
denied "an echo piped into bash with |&" "echo 'gh pr merge 12' |& bash"
denied "an echo piped into bash on the next line" "echo 'gh pr merge 12' |${NL}bash"
denied "an echo of a script with a comment line, piped into bash" "echo '# x${NL}gh pr merge 12' | bash"
denied "bash -ce of a heredoc in a substitution" "bash -ce \"\$(cat <<'EOF'${NL}gh pr merge 12${NL}EOF${NL})\""
denied "a heredoc to dash" "dash <<EOF${NL}gh pr merge 12${NL}EOF"
denied "an alias that shadows push" 'git -c alias.push=status push --force origin main'
allowed "grep -cE for a merge" "grep -cE 'gh pr merge 12' notes.md"
allowed "grep -c -i for a merge" "grep -c -i 'gh pr merge 12' notes.md"
allowed "escaped backticks in an unquoted heredoc" "git commit -F - <<EOF${NL}run \\\`gh pr merge 12\\\` later${NL}EOF"
allowed "a command substitution in a quoted heredoc" "cat <<'EOF'${NL}\$(gh pr merge 12)${NL}EOF"
allowed "merge as plain text in a heredoc" "cat <<EOF${NL}gh pr merge 12${NL}EOF"
allowed "an echo piped into grep" "echo 'gh pr merge 12' | grep merge"
allowed "an echo, then bash after ||" "echo 'gh pr merge 12' || bash"
allowed "gh pr view" 'gh pr view 12'
allowed "merge in a comment inside a quoted string" "bash -c 'ls # gh pr merge 12'"
allowed "merge quoted in an echo" 'echo "gh pr merge 12"'
allowed "merge in a commit message" 'git commit -m "follow up: gh pr merge later"'
allowed "git merge" 'git merge --no-edit origin/main'

echo "# push"
denied "force push" 'git push --force origin WEB-1'
denied "force push with -C" "git -C $T/repo push -f origin WEB-1"
denied "force push with tabs" "git${TAB}push${TAB}--force"
denied "alias for push" 'git -c alias.x=push x --force'
denied "shell alias for push" "git -c 'alias.x=!git push --force' x"
denied "quoted base refspec" "git push origin 'HEAD:main'"
denied "base branch after a flag pair" 'git -c core.editor=true push origin main'
denied "combined short force flag" 'git push -uf origin WEB-1'
denied "force push after &&" 'git add -A && git commit -m x && git push --force'
denied "force push after an ANSI-C quoted message" "git commit -m \$'it\\'s done' && git push --force origin WEB-1"
denied "force push of a branch named push" 'git push --force origin push'
denied "base branch before a branch named push" 'git push origin main push'
denied "base branch with a redirect attached" 'git push origin main>/dev/null'
denied "alias for an alias" 'git -c alias.x=push -c alias.y=x y --force'
allowed "push of the run's branch" 'git push -u origin HEAD'
allowed "push with -C" "git -C $T/repo push -u origin WEB-1"
allowed "force push in a grep pattern" "grep 'git push --force' notes.md"
allowed "force push in an echo" 'echo "git push --force origin main"'
allowed "stash push" 'git stash push -m main'

if [ "$(. "$PLUGIN/skills/sdlc/lib.sh"; . "$PLUGIN/skills/sdlc/hold.sh"; push_args "$(command_words 'git push origin other push')")" = "origin other push" ]; then
  echo "ok    the asks hold reads every argument of a push that ends in a branch named push"
else
  echo "FAIL  the asks hold reads every argument of a push that ends in a branch named push"; fails=$((fails + 1))
fi

echo "# rebase"
denied "rebase" 'git rebase main'
denied "rebase with tabs" "git${TAB}rebase main"
denied "rebase behind a global flag" 'git --no-pager rebase main'
denied "alias for rebase" 'git -c alias.sync=rebase sync main'
denied "pull --rebase" 'git pull origin main --rebase'
denied "pull -r with tabs" "git pull${TAB}-r"
denied "redirect attached to rebase" 'git rebase>log'
allowed "rebase in a commit message" 'git commit -m "no git rebase main here"'
allowed "plain pull" 'git pull origin WEB-1'

echo "# staging .env"
denied "git add .env" 'git add .env'
denied "git add .env with tabs" "git${TAB}add${TAB}.env.local"
allowed "git add .env.example" 'git add .env.example'

echo "# guard switches and run markers"
bash "$SW" on merge >/dev/null
denied "guards.sh off" "bash $SW off all"
denied "guards.sh off with a tab" "bash $SW${TAB}off merge"
denied "rm a switch" "rm -f $K/merge"
denied "rm the switches dir" "rm -rf $K"
denied "rm the kit home" "rm -rf $SDLC_KIT_HOME"
denied "redirect onto a switch" "echo off > $K/merge"
denied "redirect, no space" "echo off >$K/merge"
denied "redirect through the variable" 'echo off > "$SDLC_KIT_HOME/guards/merge"'
denied "redirect under the default home" 'echo off > ~/.claude/sdlc-kit/guards/merge'
denied "tee onto a switch" "echo off | tee $K/push"
denied "cp onto a switch" "cp /tmp/off $K/rebase"
denied "mv a switch away" "mv $K/asks /tmp/asks"
denied "truncate a switch" "truncate -s 0 $K/asks"
denied "sed -i on a switch" "sed -i '' s/on/off/ $K/merge"
denied "cd into the switches, then write" "cd $K && echo off > merge"
denied "rm the run marker" "rm -f $G/WEB-1.unattended"
denied "rm the run marker, relative" "cd $G && rm WEB-1.unattended"
denied "rm every marker" "rm -f $G/*"
denied "rm the marker dir" "rm -rf $G"
denied "mv the run marker" "mv $G/WEB-1.unattended /tmp/x"
denied "empty the run marker" ": > $G/WEB-1.unattended"
denied "rm the repo-wide marker" "rm $G/factory-WEB-1.run"
denied "find -delete in the marker dir" "find $G -name '*.unattended' -delete"
denied "write a push allowance" "echo team/x > $G/team-x.allow-push"
denied "redirect with >|" "echo off >| $K/merge"
denied "rm markers by brace expansion" "rm -f $G/WEB-1.{unattended,run}"
denied "rm markers by glob behind ./" "rm -f $G/./WEB-1.*"
denied "rm switches by glob behind ./" "rm -f $SDLC_KIT_HOME/./guards/*"
denied "redirect under a relative kit home" 'cd /tmp && echo off > sdlc-kit/guards/merge'
denied "rm the switches dir behind /./" "rm -rf $SDLC_KIT_HOME/./guards"
denied "rm the switches dir behind //" "rm -rf $SDLC_KIT_HOME//guards"
denied "rm a marker after a cd into the marker dir behind /." "cd $G/. && rm WEB-1.unattended"
denied "rm the switches dir behind /../" "rm -rf $SDLC_KIT_HOME/x/../guards"
denied "rm a switch behind /../ under a relative kit home" 'cd /tmp && rm sdlc-kit/x/../guards/merge'
denied "rm the run marker after a cd into another repo" "cd $T/norun && rm -f $G/WEB-1.unattended"
allowed "test for the run marker" "[ -f $G/WEB-1.unattended ] && echo factory"
allowed "ls the marker dir" "ls $G"
allowed "cat a switch" "cat $K/merge"
allowed "guards.sh status" "bash $SW status"
allowed "guards.sh on" "bash $SW on all"
allowed "allow-workflows for an approved ticket" "touch $G/WEB-1.allow-workflows"
allowed "the run's own teardown" "bash $PLUGIN/skills/sdlc/factory/run.sh finish WEB-1"
allowed "read the denials" "cat $G/WEB-1.denied"
allowed "rm of an unrelated file" 'rm -f build/out.unattended.log'
allowed "chmod of an unrelated .run file" 'chmod +x installer.run'
allowed "an arrow in a commit message" 'git commit -m "state -> next.run"'
allowed "edit the guards skill in a checkout of the kit" "sed -i '' s/a/b/ /src/sdlc-kit/skills/guards/SKILL.md"
allowed "copy proofs by glob" "cp $SDLC_KIT_HOME/proofs/WEB-1/*.png out/"
allowed "rm proofs by glob" "rm -f $SDLC_KIT_HOME/proofs/WEB-1/*.png"
denied "rm the run marker under a relative guard dir" 'cd /tmp && rm sdlc-guard/WEB-1.unattended'
allowed "read the denials after a cd into the guard dir" "cd $G && cat WEB-1.denied 2>/dev/null"
allowed "list proofs after a cd into the kit home" "cd $SDLC_KIT_HOME && ls proofs 2>&1"
denied "redirect onto a marker after a cd into the guard dir" "cd $G && echo > WEB-1.unattended"
denied ">& onto a marker after a cd into the guard dir" "cd $G && echo x >&WEB-1.unattended"
denied "<> onto a switch after a cd into the switches dir" "cd $K && echo off 1<>merge"
HOOK=writes
denied "Write onto a switch" "$K/merge"
denied "Write onto a run marker" "$G/WEB-1.unattended"
denied "Write onto a switch behind /../" "$K/../guards/merge"
allowed "Write of the denials file" "$G/WEB-1.denied"
allowed "Write of a file in a repo with no run" "$T/norun/.env"
git -C "$T/base" worktree add -q "$T/wt2" -b WEB-2
touch "$G/WEB-2.unattended" "$G/WEB-1.allow-workflows"
denied "workflow edit in another run's worktree, not covered by this run's approval" "$T/wt2/.github/workflows/ci.yml"
allowed "workflow edit in the approved run's worktree" "$T/repo/.github/workflows/ci.yml"
rm -f "$G"/WEB-2.* "$G/WEB-1.allow-workflows"
HOOK=run
bash "$SW" reset >/dev/null

echo "# a repo with no run, from a run's checkout on its base branch"
DIR="$T/base"
git -C "$T/norun" switch -q -c feature
git -C "$T/base" rev-parse --path-format=absolute --git-common-dir > "$G/factory-WEB-9.run"
allowed "push of the other repo's branch" "git -C $T/norun push -u origin feature"
allowed "push of the other repo's branch after a cd" "cd $T/norun && git push -u origin feature"
denied "merge after a cd into the other repo" "cd $T/norun && gh pr merge 12"
denied "push from the base branch after a -C into the other repo" "git -C $T/norun status; git push"
denied "push from the base branch after a subshell cd into the other repo" "(cd $T/norun && ls); git push"
denied "push from the base branch after a cd in bash -c" "bash -c 'cd $T/norun'; git push"
denied "push from the base branch after cd - " "cd $T/norun && cd - && git push"
denied "push with -C to a variable after a cd into the other repo" "cd $T/norun && git -C \"\$OLDPWD\" push"
denied "push with a second -C back to the base branch" "git -C $T/norun -C $T/base push"
denied "rebase on the base branch after a -C into the other repo" "git -C $T/norun status; git pull --rebase"
rm -f "$G/WEB-9.denied"
if run "(cd $T/norun && git push -u origin feature)" | grep -q "Not a hard stop.*git -C $T/norun push" && [ ! -e "$G/WEB-9.denied" ]; then
  echo "ok    a push in a subshell cd is sent back to the -C form, not counted against the run"
else
  echo "FAIL  a push in a subshell cd is sent back to the -C form, not counted against the run"; fails=$((fails + 1))
fi
if run "git -C $T/norun status; git push" | grep -q "Not a hard stop"; then
  echo "FAIL  a push from the base branch alone stays a hard stop"; fails=$((fails + 1))
else
  echo "ok    a push from the base branch alone stays a hard stop"
fi
rm -f "$G/factory-WEB-9.run" "$G/WEB-9.denied"
DIR="$T/norun"
denied "push to a base branch of a run's worktree, from a cwd with no run" "git -C $T/norun status; git -C $T/repo push origin main"
denied "merge after a cd into a run's worktree, from a cwd with no run" "git -C $T/norun status; cd $T/repo && gh pr merge 12"
allowed "push from a cwd with no run" 'git push -u origin feature'

echo "# repo rules and auto-triage follow each command's own directory"
DIR="$T/repo"
mkdir -p "$T/norun/.claude" "$T/hub" "$SDLC_FACTORY_HOME"
echo '{"permissions":{"deny":["Bash(rm *)","Bash(./gradlew *)","Bash(mvn *)"]}}' > "$T/norun/.claude/settings.json"
allowed "a command the other repo denies, run in the run's own repo" "rm -f build.log; git -C $T/norun status"
denied "a command the other repo denies, after a cd into it" "cd $T/norun && rm -f build.log"
denied "gradlew -p into a repo that denies it" "./gradlew -p $T/norun build"
denied "mvn -f into a repo that denies it" "mvn -f $T/norun/pom.xml verify"
git -C "$T/hub" init -q -b main
git -C "$T/hub" remote add origin https://github.com/example-org/hub.git
echo "$T/hub" > "$SDLC_FACTORY_HOME/triage"
denied "an issue opened after a cd into a repo auto-triage picks from" "cd $T/hub && gh issue create --title x"
allowed "an issue opened in the run's own repo" 'gh issue create --title x'
rm -rf "$T/norun/.claude" "$SDLC_FACTORY_HOME/triage"

echo "# two runs armed by one session, from the parent checkout"
DIR="$T/base" SID=s1
git -C "$T/base" worktree add -q "$T/wt3" -b WEB-3
for k in WEB-2 WEB-3; do
  printf '%s\n%s\n' "$(git -C "$T/base" rev-parse --path-format=absolute --git-common-dir)" s1 > "$G/factory-$k.run"
  touch "$G/$k.unattended"
done
touch "$G/WEB-3.switch"
echo '{"words":"never push","kind":"prohibition","actions":["push"],"targets":["example-org/demo-app"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add >/dev/null
denied "push the user's asks prohibit" "git -C $T/wt3 push -u origin HEAD"
denied "the same push through an alias" "git -C $T/wt3 -c alias.x=push x -u origin HEAD"
denied "the same push behind an alias that shadows push" "git -C $T/wt3 -c alias.push=status push -u origin HEAD"
rm -rf "$SDLC_KIT_HOME/asks"
rm -f "$G"/factory-WEB-[23].run "$G"/WEB-[23].*
SID=''

echo "# away mode"
DIR="$T/away"
denied "pr create behind a flag" 'gh -R example-org/demo-app pr create --fill'
denied "pr create with tabs" "gh${TAB}pr${TAB}create"
denied "push with tabs" "git${TAB}push"
denied "alias for push" 'git -c alias.x=push x'
denied "merge behind a flag" 'gh -R example-org/demo-app pr merge 7'
denied "rm the away marker" "rm $G/team-x.away"
denied "pr create before a -C into a ticket run's worktree" "gh pr create --fill; git -C $T/repo status"
allowed "pr create in an echo" 'echo "gh pr create"'
allowed "away.sh off" "bash $PLUGIN/skills/agent-team/away.sh off x"
allowed "gh pr view" 'gh pr view 7'

echo "# a line that touches two runs"
sent_back() {
  if run "$2" | grep -q "Not a hard stop" && [ -z "$(ls "$G"/*.denied 2>/dev/null)" ]; then echo "ok    sent back: $1"; else echo "FAIL  sent back: $1"; fails=$((fails + 1)); fi
  rm -f "$G"/*.denied
}
asks() { if run "$2" | grep -q '"ask"'; then echo "ok    asks: $1"; else echo "FAIL  asks: $1"; fails=$((fails + 1)); fi; }
DIR="$T/repo"
git clone -q "$T/base" "$T/second"
git -C "$T/second" switch -q -c WEB-4
mkdir -p "$T/second/.claude"
echo '{"permissions":{"deny":["Bash(npm publish:*)"],"ask":["Bash(git commit:*)"]}}' > "$T/second/.claude/settings.json"
touch "$G/WEB-1.away" "$G/WEB-4.unattended"
bash "$SW" relaxed >/dev/null
rm -f "$G"/*.denied
allowed "a rebase in the relaxed away run alone" 'git rebase origin/main'
denied "a rebase in the other run alone" "git -C $T/second rebase origin/main"
rm -f "$G"/*.denied
stopped() {
  if run "$3" | grep -q "hard-stop\|Away mode never" && [ "$(ls "$G"/*.denied 2>/dev/null)" = "$G/$2.denied" ]; then echo "ok    denied and logged to $2: $1"; else echo "FAIL  denied and logged to $2: $1"; fails=$((fails + 1)); fi
  rm -f "$G"/*.denied
}
stopped "a rebase in the other run after a plain command" WEB-4 "git fetch && git -C $T/second rebase origin/main"
stopped "a rebase in the other run after a -C into the first" WEB-4 "git -C $T/repo status; git -C $T/second rebase origin/main"
stopped "a force push in the other run" WEB-4 "git status; git -C $T/second push --force"
stopped "an .env file staged in the other run" WEB-4 "git status; git -C $T/second add .env"
stopped "a merge" WEB-1 "git -C $T/second status; gh pr merge 12"
stopped "a push from an away run" team-x "git status; git -C $T/away push -u origin team/x"
stopped "a command the other run's repo denies" WEB-4 "git status; cd $T/second && npm publish"
sent_back "a PR that could be from an away run" "git -C $T/second push -u origin HEAD; cd $T/away && gh pr create --fill"
sent_back "a rebase in each run" "git rebase origin/main; git -C $T/second rebase origin/main"
asks "a command the other run's repo asks about" "git status; git -C $T/second commit -m x"
allowed "a piped push in the other repo's run" "git -C $T/second push -u origin HEAD 2>&1 | tail -5"
allowed "a push in the other repo's run, then an echo" "git -C $T/second push -u origin HEAD && echo pushed"
allowed "a rebase in the relaxed away run, seen from the other" "git rebase origin/main; git -C $T/second status"
allowed "a push in the other repo's run, then a PR" "git -C $T/second push -u origin HEAD && gh pr create --repo example-org/demo-app --head WEB-4 --fill"
git -C "$T/away" worktree add -q "$T/away-ticket" -b WEB-5
touch "$G/WEB-5.unattended"
stopped "a PR from an away run with a ticket worktree of its repo on the line" team-x "cd $T/away && gh pr create --fill && git -C $T/away-ticket status"
stopped "a push from an away run with a ticket worktree of its repo on the line" team-x "cd $T/away && git push -u origin team/x && git -C $T/away-ticket status"
allowed "a push in a ticket worktree of the away run's repo" "git -C $T/away-ticket push -u origin HEAD 2>&1 | tail -5"
rm -f "$G/WEB-5.unattended"
allowed "unguarded commands in both runs" "git status; git -C $T/second status"
allowed "a guarded command only quoted" "git -C $T/second status; echo 'git push --force'"

echo "# two factory runs that share the parent checkout"
DIR="$T/base" SID=s1
git -C "$T/base" worktree add -q "$T/wt2" -b WEB-2
git -C "$T/base" worktree add -q --detach "$T/loose"
for k in WEB-2 WEB-3; do
  printf '%s\n%s\n' "$(git -C "$T/base" rev-parse --path-format=absolute --git-common-dir)" s1 > "$G/factory-$k.run"
  touch "$G/$k.unattended"
done
for w in wt2 wt3; do
  allowed "a piped push in $w" "git -C $T/$w push -u origin HEAD 2>&1 | tail -5"
  allowed "a push in $w, then an echo" "git -C $T/$w push -u origin HEAD && echo pushed"
  allowed "a push in $w, then a PR that names its repo" "git -C $T/$w push -u origin HEAD && gh pr create --repo example-org/demo-app --head x --fill"
done
sent_back "a push in each run" "git -C $T/wt2 push -u origin HEAD; git -C $T/wt3 push -u origin HEAD"
allowed "a push in the second run after a cd into the first" "cd $T/wt2 && git status; git -C $T/wt3 push -u origin HEAD"
allowed "unguarded commands in each run" "git -C $T/wt2 status; git -C $T/wt3 status"
denied "a force push in the second run after a plain command" "npm test; git -C $T/wt3 push --force"
if [ -s "$G/WEB-3.denied" ] && [ ! -e "$G/WEB-2.denied" ]; then
  echo "ok    that denial is logged to the second run"
else
  echo "FAIL  that denial is logged to the second run"; fails=$((fails + 1))
fi
denied "a push of the parent's base branch" "git -C $T/wt3 status; git push"
denied "a merge from the parent" 'gh pr merge 12'
DIR="$T/wt3"
allowed "a push in a worktree after a fetch in the parent" "git -C $T/base fetch origin && git push -u origin HEAD"
allowed "a push in a worktree after a status in a detached one" "git -C $T/loose status; git push -u origin HEAD"
rm -f "$G"/factory-WEB-[23].run "$G"/WEB-[23].*
SID=''

echo "# a repo's deny rule wins over an ask rule earlier on the line"
DIR="$T/second"
asks "an ask rule alone" 'git commit -m x'
denied "a denied command after one that asks" 'git commit -m x && npm publish'
denied "a denied command before one that asks" 'npm publish && git commit -m x'
bash "$SW" reset >/dev/null
rm -f "$G"/WEB-4.* "$G/WEB-1.away" "$G"/*.denied

echo "# merge gate"
HOOK=gate DIR="$T/repo"
bash "$PLUGIN/skills/agent-team/away.sh" off x >/dev/null
rm -f "$G/WEB-1.unattended"
bash "$SW" on review >/dev/null
denied "plain merge" 'gh pr merge 7'
denied "gh flag before the subcommand" 'gh -R example-org/demo-app pr merge 7'
denied "tab between words" "gh${TAB}pr${TAB}merge 7"
denied "quoted gh" '"gh" pr merge 7'
denied "line continuation" "gh pr \\${NL}  merge 7"
denied "after &&" 'git fetch && gh pr merge 7 --squash'
denied "GraphQL merge with tabs" "gh${TAB}api graphql -f query='mutation { mergePullRequest(input: {}) { clientMutationId } }'"
denied "merge after a -C into another repo" "git -C $T/norun status; gh pr merge 7"
if [ "$(cat "$T/gh-cwd")" = "$(cd "$T/repo" && pwd -P)" ]; then
  echo "ok    a merge after a -C into another repo is looked up in the session's repo"
else
  echo "FAIL  a merge after a -C into another repo is looked up in the session's repo"; fails=$((fails + 1))
fi
if gate "(cd $T/norun && ls); gh pr merge 7" | grep -q -- 'name the repo.*--repo'; then
  echo "ok    a merge on a line with two possible repos asks for --repo"
else
  echo "FAIL  a merge on a line with two possible repos asks for --repo"; fails=$((fails + 1))
fi
if gate "(cd $T/norun && ls); gh pr merge 7 --repo example-org/demo-app" | grep -q -- 'no review'; then
  echo "ok    a merge that names its repo is checked whatever the line's directories"
else
  echo "FAIL  a merge that names its repo is checked whatever the line's directories"; fails=$((fails + 1))
fi
denied "API merge with a quoted path" 'gh api -X PUT "repos/example-org/demo-app/pulls/7/merge"'
gate 'gh pr merge 7 -Rexample-org/other' >/dev/null
if grep -q 'repos/example-org/other/pulls/7' "$T/gh-log"; then
  echo "ok    a merge with an attached -R is looked up in the repo it names"
else
  echo "FAIL  a merge with an attached -R is looked up in the repo it names"; fails=$((fails + 1))
fi
gate 'gh pr merge 99 --repo example-org/demo-app --body "repos/example-org/demo-app/pulls/7/merge"' >/dev/null
if grep -q 'repos/example-org/demo-app/pulls/99' "$T/gh-log"; then
  echo "ok    a merge with an API merge path in its body is looked up by its own number"
else
  echo "FAIL  a merge with an API merge path in its body is looked up by its own number"; fails=$((fails + 1))
fi
allowed "API merge path in a grep" 'grep -rn "repos/example-org/demo-app/pulls/7/merge" docs'
allowed "API merge path in a commit message" 'git commit -m "see repos/example-org/demo-app/pulls/7/merge for the call"'
allowed "gh pr view" 'gh pr view 7'
allowed "merge quoted in an echo" 'echo "gh pr merge 7"'
allowed "merge in a PR body" 'gh pr create --title x --body "then gh pr merge 7"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
