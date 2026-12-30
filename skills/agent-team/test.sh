#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
AWAY="$PLUGIN/skills/agent-team/away.sh"
GUARD="$PLUGIN/skills/sdlc/guard.sh"
T="$(mktemp -d)"
export PLUGIN AWAY GUARD SDLC_GUARD_DIR="$T/guard" SDLC_KIT_HOME="$T/kit"
G="$SDLC_GUARD_DIR"
unset CLAUDE_CODE_SESSION_ID
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

mkdir -p "$G"
for r in a b; do
  git -C "$T" init -q -b main "$r"
  git -C "$T/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
A="$(cd "$T/a" && pwd -P)" B="$(cd "$T/b" && pwd -P)"
git -C "$A" switch -q -c team/fix-login
WT="$T/wt"
git -C "$A" worktree add -q -b agent-wt "$WT" main

g() { jq -cn --arg c "$1" --arg d "${2:-$A}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$GUARD"; }

echo "# away.sh"
check "on writes marker with the repo's common dir" 'bash $AWAY on fix-login $A >/dev/null && [ "$(cat $G/team-fix-login.away)" = "$A/.git" ]'
check "on prints the marker path" '[ "$(bash $AWAY on fix-login $A)" = "$G/team-fix-login.away" ]'
check "on with a non-repo dir exits 1" '! bash $AWAY on x $T >/dev/null 2>&1'
check "bad args exit 1" '! bash $AWAY sideways >/dev/null 2>&1'
rm -f "$G"/team-*

echo "# guard away"
check "silent without a marker" '[ -z "$(g "git push -u origin HEAD")" ]'
bash "$AWAY" on fix-login "$A" >/dev/null
check "push denied" 'g "git push -u origin HEAD" | grep -q "\"deny\""'
check "push via -C denied" 'g "git -C $A push" "$T" | grep -q "\"deny\""'
check "gh pr create denied" 'g "gh pr create --title t" | grep -q "\"deny\""'
check "gh pr merge denied" 'g "gh pr merge 1" | grep -q "\"deny\""'
check "commit allowed" '[ -z "$(g "git commit -m x")" ]'
check "npm test allowed" '[ -z "$(g "npm test")" ]'
check "other stacks' test runners allowed" '[ -z "$(g "uv run pytest")$(g "cargo test")$(g "make -C $A test")" ]'
check "push from a worktree of the repo denied" 'g "git push" "$WT" | grep -q "\"deny\""'
check "push in an unrelated repo allowed" '[ -z "$(g "git push" "$B")" ]'
check "reason names away.sh off" 'g "git push" | grep -q "away.sh off fix-login"'
check "reason gives away.sh absolute path" 'g "git push" | grep -qF "bash $AWAY off fix-login"'
check "git -c k=v push denied" 'g "git -c core.pager=cat push" | grep -q "\"deny\""'
check "git --no-pager push denied" 'g "git --no-pager push" | grep -q "\"deny\""'
check "git -C quoted path push denied" 'g "git -C \"$A\" push" "$T" | grep -q "\"deny\""'
check "git log --grep push allowed" '[ -z "$(g "git log --grep=pushed")" ]'
check "rebase denied in away mode" 'g "git rebase main" | grep -q "\"deny\".*rebasing"'
check ".env edit denied in away mode" 'jq -cn --arg p "$A/.env" --arg d "$A" "{tool_name: \"Edit\", tool_input: {file_path: \$p}, cwd: \$d}" | bash $GUARD | grep -q "\"deny\""'

check "denials logged to team-<slug>.denied" 'grep -q "push" $G/team-fix-login.denied'
out="$(bash "$AWAY" off fix-login)"
check "off prints denials" 'grep -q "push" <<<"$out"'
check "off removes marker and denials" '[ ! -f $G/team-fix-login.away ] && [ ! -f $G/team-fix-login.denied ]'
check "push allowed after off" '[ -z "$(g "git push")" ]'
check "off with nothing armed is silent" '[ -z "$(bash $AWAY off fix-login)" ]'

echo "# guard away --allow-branch-push"
check "on with a bad 4th arg exits 1" '! bash $AWAY on fix-login $A --sideways >/dev/null 2>&1'
check "no flag, push of the team branch denied" 'bash $AWAY on fix-login $A >/dev/null && g "git push -u origin team/fix-login" | grep -q "\"deny\""'
bash "$AWAY" off fix-login >/dev/null
bash "$AWAY" on fix-login "$A" --allow-branch-push >/dev/null
check "flag writes the allowed branch" '[ "$(cat $G/team-fix-login.allow-push)" = team/fix-login ]'
check "push of the team branch allowed" '[ -z "$(g "git push -u origin team/fix-login")" ]'
check "push of the team branch via -C allowed" '[ -z "$(g "git -C $A push origin team/fix-login" "$T")" ]'
check "push of another branch denied" 'g "git push origin team/other" | grep -q "\"deny\""'
check "bare push denied" 'g "git push" | grep -q "\"deny\""'
check "force push of the team branch denied" 'g "git push -f origin team/fix-login" | grep -q "\"deny\""'
check "refspec to main denied" 'g "git push origin team/fix-login:main" | grep -q "\"deny\""'
check "chained push denied" 'g "git push origin team/fix-login && git push origin main" | grep -q "\"deny\""'
offered() { grep -oE '`git -C [^`]+`' | tr -d '`'; }
out=$(g "git status && git push -u origin team/fix-login https://user:s3cret@github.com/org/a.git; echo done")
check "a chained push of the team branch is told the one command to run" '[ "$(offered <<<"$out")" = "git -C $(git -C $A rev-parse --show-toplevel) push -u origin team/fix-login" ] && [ -z "$(g "$(offered <<<"$out")")" ]'
check "without repeating what was typed" '! grep -q s3cret <<<"$out"'
check "no other push is offered one" '[ -z "$(g "git push origin team/fix-login-2 && ls" | offered)$(g "git push origin main; ls" | offered)$(g "git push origin team/fix-login:main" | offered)" ]'
check "gh pr create still denied" 'g "gh pr create --title t" | grep -q "\"deny\""'
bash "$AWAY" off fix-login >/dev/null
check "off removes the allow-push file" '[ ! -f $G/team-fix-login.allow-push ]'
bash "$AWAY" on fix-login "$A" --allow-branch-push >/dev/null
check "re-arming without the flag drops the exemption" 'bash $AWAY on fix-login $A >/dev/null && [ ! -f $G/team-fix-login.allow-push ] && g "git push origin team/fix-login" | grep -q "\"deny\""'
bash "$AWAY" off fix-login >/dev/null

echo "# guard away, per session"
gs() { jq -cn --arg c "$2" --arg d "${3:-$A}" --arg s "$1" '{session_id: $s, tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$GUARD" ${4:+"$4"}; }
CLAUDE_CODE_SESSION_ID=away-1 bash "$AWAY" on fix-login "$A" >/dev/null
check "marker records the arming session" '[ "$(sed -n 2p $G/team-fix-login.away)" = away-1 ]'
for c in "git push -u origin HEAD" "gh pr create --title t" "gh pr merge 1"; do
  check "arming session denied: $c" 'gs away-1 "'"$c"'" | grep -q "\"deny\""'
  check "other session allowed: $c" '[ -z "$(gs other "'"$c"'")" ]'
done
check "arming session denied from a worktree" 'gs away-1 "git push" "$WT" | grep -q "\"deny\""'
check "a call without a session id is denied" 'g "git push" | grep -q "\"deny\""'
check "Codex ignores the recorded session and denies" 'gs other "git push" "$A" codex | grep -q "\"deny\""'
CLAUDE_CODE_SESSION_ID=away-2 bash "$AWAY" on other-task "$A" >/dev/null
check "two away sessions in one repo each get their own run" 'gs away-1 "git push" | grep -q "off fix-login" && gs away-2 "git push" | grep -q "off other-task"'
bash "$AWAY" off fix-login >/dev/null
check "disarming one run leaves the other session guarded" '[ -z "$(gs away-1 "git push")" ] && gs away-2 "git push" | grep -q "\"deny\""'
bash "$AWAY" off other-task >/dev/null
bash "$AWAY" on fix-login "$A" >/dev/null
check "a marker armed without a session guards every session" 'gs other "git push" | grep -q "\"deny\""'
bash "$AWAY" off fix-login >/dev/null

echo "# agents"
fm_in() { awk '/^---$/{n++; next} n==1' "$1" | grep -E "^$2:" | sed -E "s/^$2: *//"; }
body_in() { awk '/^---$/{n++; next} n>=2' "$1"; }
body() { body_in "$PLUGIN/agents/$1.md"; }
agent() {
  local a=$1 model=$2 effort=$3 tools=$4 tag=$5 agy_model=$6
  local cf="$PLUGIN/.claude-plugin/agents/$a.md" af="$PLUGIN/agents/$a.md"
  check "$a: Claude and Antigravity files exist" '[ -f "'"$cf"'" ] && [ -f "'"$af"'" ]'
  check "$a: name matches file" '[ "$(fm_in "'"$cf"'" name)" = "'"$a"'" ] && [ "$(fm_in "'"$af"'" name)" = "'"$a"'" ]'
  check "$a: Claude model $model" '[ "$(fm_in "'"$cf"'" model)" = "'"$model"'" ]'
  check "$a: Claude effort $effort" '[ "$(fm_in "'"$cf"'" effort)" = "'"$effort"'" ]'
  check "$a: Claude tools ${tools:-all}" '[ "$(fm_in "'"$cf"'" tools)" = "'"$tools"'" ]'
  check "$a: Antigravity model $agy_model, subagent-only" '[ "$(fm_in "'"$af"'" model)" = "'"$agy_model"'" ] && [ "$(fm_in "'"$af"'" subagent)" = true ] && [ "$(fm_in "'"$af"'" mainAgent)" = false ]'
  check "$a: Claude and Antigravity bodies match" 'diff -u <(body_in "'"$cf"'") <(body_in "'"$af"'") >/dev/null'
  check "$a: body has $tag" 'body "'"$a"'" | grep -qF "'"$tag"'"'
}
agent implementer sonnet high "" "IMPLEMENTED:" inherit
agent tester sonnet high "Read, Grep, Glob, Edit, Write, Bash" "TESTS:" inherit
agent verifier sonnet xhigh "Read, Grep, Glob, Bash, WebSearch, WebFetch" "VERDICT:" inherit
agent consultant opus high "Read, Grep, Glob, WebSearch, WebFetch" "DECISION:" pro
agent scout haiku low "Read, Grep, Glob, Bash" "file:line" flash
agent prover sonnet high "Read, Grep, Glob, Bash, Write, Edit, mcp__playwright__browser_navigate, mcp__playwright__browser_snapshot, mcp__playwright__browser_click, mcp__playwright__browser_type, mcp__playwright__browser_take_screenshot, mcp__playwright__browser_close" "PROVE-IT:" inherit
agent scoper opus high "Read, Bash" "SCOPE:" pro
agent design-critic opus high "Read, mcp__playwright__browser_navigate, mcp__playwright__browser_navigate_back, mcp__playwright__browser_snapshot, mcp__playwright__browser_click, mcp__playwright__browser_type, mcp__playwright__browser_press_key, mcp__playwright__browser_hover, mcp__playwright__browser_select_option, mcp__playwright__browser_resize, mcp__playwright__browser_emulate_media, mcp__playwright__browser_evaluate, mcp__playwright__browser_wait_for, mcp__playwright__browser_take_screenshot, mcp__playwright__browser_close" "DESIGN-CRITIC:" pro
for a in cook expo; do
  check "$a: Claude and Antigravity bodies match" 'diff -u <(body_in "$PLUGIN/.claude-plugin/agents/'"$a"'.md") <(body_in "$PLUGIN/agents/'"$a"'.md") >/dev/null'
done
check "prover: never production" 'body prover | grep -qF "Production, never"'
check "prover: sets DIR up with setup-deps.sh" 'body prover | grep -qF "implement/setup-deps.sh"'
check "prover: never prints env files" 'body prover | grep -qF "use them, never show them"'
check "prover: blocks third-party hosts" 'body prover | grep -qF "context.route"'
check "implementer: worktree commits" 'body implementer | grep -qF "worktree"'
check "consultant: body has ESCALATE:" 'body consultant | grep -qF "ESCALATE:"'

echo "# skill"
SK="$PLUGIN/skills/agent-team/SKILL.md"
check "skill: name agent-team" 'grep -qx "name: agent-team" $SK'
for h in Arguments Brigade "The brief" Flow "Talking to the user" "Away mode" "Native mode" Reports; do
  check "skill: heading $h" 'grep -qx "## '"$h"'" $SK'
done
refs_ok() {
  local r
  for r in $(grep -oE 'sdlc-kit:[a-z-]+' "$SK" | sort -u | sed 's/sdlc-kit://'); do
    [ -f "$PLUGIN/agents/$r.md" ] || [ -f "$PLUGIN/skills/$r/SKILL.md" ] || { echo "  missing sdlc-kit:$r"; return 1; }
  done
}
check "skill: every sdlc-kit:<x> exists" 'refs_ok'
for s in "status --porcelain" "git stash pop" "diff --cached" "cherry-pick --abort" "re-source" "cherry-pick" "away.sh on" "away.sh off" "--allow-branch-push" "PROVE-IT:" "Decided by consultant" "Parked for you" 'isolation: "worktree"' "-2"; do
  check "skill: mentions $s" 'grep -qF -- '"'$s'"' $SK'
done

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
