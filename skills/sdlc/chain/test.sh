#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329,SC2013,SC2015
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/chain/run.sh"
GUARD="$PLUGIN/skills/sdlc/guard.sh"
STAGE="$PLUGIN/skills/sdlc/stage.sh"
HOOK="$PLUGIN/skills/check-pr/on-pr-create.sh"
ROUTING="$PLUGIN/skills/sdlc/chain/routing.md"
T="$(mktemp -d)"
export PLUGIN RUN GUARD HOOK SDLC_GUARD_DIR="$T/guard" SDLC_KIT_HOME="$T/kit"
G="$SDLC_GUARD_DIR"
unset CLAUDE_CODE_SESSION_ID
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

echo "# routing table"
row() { grep -E "^\| $1 \|" "$ROUTING"; }
for d in "$PLUGIN"/skills/*/; do
  s="$(basename "$d")"
  [ -f "$d/SKILL.md" ] || continue
  check "row for $s" 'row '"$s"' >/dev/null'
done
check "no row for a missing skill" '! grep -E "^\| [a-z-]+ \|" $ROUTING | grep -vE "^\| skill \|" | cut -d"|" -f2 | tr -d " " | while read -r s; do [ -f $PLUGIN/skills/$s/SKILL.md ] || echo $s; done | grep -q .'
check "every mode is fork, inline, handoff or never" '! grep -E "^\| [a-z-]+ \|" $ROUTING | grep -vE "^\| skill \|" | cut -d"|" -f3 | tr -d " " | grep -vxE "fork|inline|handoff|never" | grep -q .'
check "every fork names a model" '! grep -E "^\| [a-z-]+ \| fork \|" $ROUTING | cut -d"|" -f4 | tr -d " " | grep -vxE "haiku|sonnet|opus" | grep -q .'
spawns() { grep -qE "Agent\(|subagent_type|SendMessage" "$PLUGIN/skills/$1/SKILL.md"; }
asks() { grep -qE "AskUserQuestion|ExitPlanMode" "$PLUGIN/skills/$1/SKILL.md"; }
for s in $(grep -E "^\| [a-z-]+ \| fork \|" "$ROUTING" | cut -d"|" -f2); do
  check "fork $s spawns no subagents" '! spawns '"$s"
  check "fork $s never asks, or answers itself unattended" '! asks '"$s"' || grep -qx "## Unattended" $PLUGIN/skills/'"$s"'/SKILL.md'
done
typed_only() { grep -qx "disable-model-invocation: true" "$PLUGIN/skills/$1/SKILL.md"; }
for d in "$PLUGIN"/skills/*/; do
  s="$(basename "$d")"
  typed_only "$s" || continue
  check "typed-only $s is a never row" 'row '"$s"' | grep -qE "^\| [a-z-]+ \| never \|"'
done

git -C "$T" init -q -b main a
git -C "$T/a" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$T" init -q -b main b
A="$(cd "$T/a" && pwd -P)" B="$(cd "$T/b" && pwd -P)"
git -C "$A" switch -q -c stc-mode/fix-flake
g() { jq -cn --arg c "$1" --arg d "${2:-$A}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$GUARD"; }
pr_hook() { jq -cn --arg d "$1" '{tool_input: {command: "gh pr create --title t"}, tool_response: "https://github.com/o/r/pull/1", cwd: $d}' | bash "$HOOK"; }
e() { jq -cn --arg p "$1" --arg d "$A" '{tool_name: "Edit", tool_input: {file_path: $p}, cwd: $d}' | bash "$GUARD"; }

echo "# run.sh"
TR="$T/projects/p"
mkdir -p "$TR/sess/subagents"
export STC_MODE_TRANSCRIPTS="$T/projects"
check "on prints the marker" '[ "$(bash $RUN on fix-flake $A)" = "$G/stc-mode-fix-flake.run" ]'
check "marker holds the common dir" '[ "$(cat $G/stc-mode-fix-flake.run)" = "$A/.git" ]'
check "on with a non-repo exits 1" '! bash $RUN on x $T >/dev/null 2>&1'
check "dir prints the state dir" '[ "$(bash $RUN dir fix-flake)" = "$T/kit/stc-mode/fix-flake" ]'
u() { jq -cn --arg id "$1" --arg ts "$2" --argjson i "$3" --argjson o "$4" '{timestamp: $ts, message: {id: $id, usage: {input_tokens: $i, output_tokens: $o, cache_read_input_tokens: 10, cache_creation_input_tokens: 1}}}'; }
{
  jq -cn --arg c "bash /x/skills/sdlc/chain/run.sh on fix-flake $A" '{timestamp: "2000-01-01T00:00:00.000Z", message: {content: [{input: {command: $c}}]}}'
  u old "2000-01-01T00:00:00.000Z" 999 999
  u m1 "9999-01-01T00:00:00.000Z" 100 20
  u m1 "9999-01-01T00:00:00.000Z" 100 20
  echo "not json"
} > "$TR/sess.jsonl"
u s1 "9999-01-01T00:00:00.000Z" 5 3 > "$TR/sess/subagents/agent-1.jsonl"
check "log measures tokens since on: deduped, subagents included, old rows skipped" 'bash $RUN log fix-flake 1 review inline session ok && tail -1 $T/kit/stc-mode-runs.jsonl | jq -e ".tokens == {input: 105, cache_read: 20, cache_write: 2, output: 23} and .step == 1 and .mode == \"inline\"" >/dev/null'
check "log moves the window forward" 'bash $RUN log fix-flake 2 check-pr inline session ok && tail -1 $T/kit/stc-mode-runs.jsonl | jq -e ".tokens == {input: 105, cache_read: 20, cache_write: 2, output: 23}" >/dev/null'
mkdir -p "$T/projects/q"
jq -cn --arg c "bash /x/skills/sdlc/chain/run.sh on lone $A" '{timestamp: "2000-01-01T00:00:00.000Z", message: {content: [{input: {command: $c}}]}}' > "$T/projects/q/lone.jsonl"
u m9 "9999-01-01T00:00:00.000Z" 7 2 >> "$T/projects/q/lone.jsonl"
bash "$RUN" on lone "$B" >/dev/null
check "log works with no subagent transcripts" 'bash $RUN log lone 1 review inline session ok && tail -1 $T/kit/stc-mode-runs.jsonl | jq -e ".tokens == {input: 7, cache_read: 10, cache_write: 1, output: 2}" >/dev/null'
check "usage works with no subagent transcripts" '[ "$(bash $RUN usage $T/projects/q/lone.jsonl | jq -c .output)" = 2 ]'
mkdir -p "$T/projects/q/lone/subagents" && ln -sf "$T/nowhere.jsonl" "$T/projects/q/lone/subagents/dangling.jsonl"
check "log survives an unreadable subagent transcript" 'bash $RUN log lone 2 review inline session ok && tail -1 $T/kit/stc-mode-runs.jsonl | jq -e ".step == 2" >/dev/null'
check "log rejects a non-numeric step before touching the window" 'w="$(cat $T/kit/stc-mode/lone/since)"; ! bash $RUN log lone x review inline session ok 2>/dev/null && [ "$(cat $T/kit/stc-mode/lone/since)" = "$w" ]'
check "usage on a missing transcript fails" '! bash $RUN usage $T/none.jsonl 2>/dev/null'
bash "$RUN" off lone >/dev/null
check "off clears the token window" '[ ! -f $T/kit/stc-mode/lone/since ]'
check "log for a run never armed records null tokens" 'bash $RUN log pre-gate 1 sdlc handoff session handoff && tail -1 $T/kit/stc-mode-runs.jsonl | jq -e ".tokens == null" >/dev/null'
check "log rejects a bad mode" '! bash $RUN log fix-flake 3 x sideways haiku ok 2>/dev/null'
check "log rejects a bad outcome" '! bash $RUN log fix-flake 3 x fork haiku maybe 2>/dev/null'
check "usage totals a whole transcript" '[ "$(bash $RUN usage $TR/sess.jsonl | jq -c .)" = "{\"input\":1104,\"cache_read\":30,\"cache_write\":3,\"output\":1022}" ]'
check "report sums a run" 'bash $RUN report fix-flake | grep -q "fix-flake	2 steps	ok	in 210 · cache read 40 · cache write 4 · out 46	unmeasured steps 0"'

echo "# guard during a run"
check "push allowed" '[ -z "$(g "git push -u origin HEAD")" ]'
check "gh pr create allowed" '[ -z "$(g "gh pr create --title t")" ]'
check "gh pr merge denied" 'g "gh pr merge 1" | grep -q "\"deny\""'
check "rebase denied" 'g "git rebase main" | grep -q "\"deny\""'
check "force push denied" 'g "git push --force" | grep -q "\"deny\""'
check "push to main denied" 'g "git push origin main" | grep -q "\"deny\""'
check ".env edit denied" 'e "$A/.env" | grep -q "\"deny\""'
check "workflow edit denied" 'e "$A/.github/workflows/ci.yml" | grep -q "\"deny\""'
check "unrelated repo untouched" '[ -z "$(g "gh pr merge 1" "$B")" ]'
check "PR hook silent during a run" '[ -z "$(pr_hook $A)" ]'
check "PR hook still prompts in an unrelated repo" 'pr_hook $B | grep -q check-pr'
bash "$PLUGIN/skills/agent-team/away.sh" on fix-login "$A" >/dev/null
check "away marker wins over an stc-mode marker on the same repo" 'g "gh pr create --title t" | grep -q "Away mode"'
check "with both markers, stc-mode rules still apply (rebase)" 'g "git rebase origin/main" | grep -q "\"deny\""'
check "with both markers, stc-mode rules still apply (.env edit)" 'e "$A/.env" | grep -q "\"deny\""'
check "with both markers, away denial also reaches stc-mode off" 'grep -q "opening a PR" $G/stc-mode-fix-flake.denied'
check "with both markers, away denial is logged to the away run" 'grep -q "opening a PR" $G/team-fix-login.denied'
bash "$PLUGIN/skills/agent-team/away.sh" off fix-login >/dev/null
check "stage.sh marks the run away" 'bash $STAGE running fix-flake --recipe stc-mode && jq -e ".away==true and .recipe==\"stc-mode\"" $T/kit/runs/stc-mode-fix-flake.json >/dev/null'
out="$(bash "$RUN" off fix-flake)"
check "off prints denials" 'grep -q "merging a PR" <<<"$out"'
check "off removes the marker" '[ ! -f $G/stc-mode-fix-flake.run ] && [ ! -f $G/stc-mode-fix-flake.denied ]'
check "merge no longer guarded after off" '[ -z "$(g "gh pr merge 1")" ]'

CLAUDE_CODE_SESSION_ID=chain-1 bash "$RUN" on fix-flake "$A" >/dev/null
in_session() { jq -cn --arg s "$1" --arg d "$A" '{session_id: $s, tool_name: "Bash", tool_input: {command: "gh pr merge 1"}, cwd: $d}' | bash "$GUARD"; }
pr_in_session() { jq -cn --arg s "$1" --arg d "$A" '{session_id: $s, tool_input: {command: "gh pr create --title t"}, tool_response: "https://github.com/o/r/pull/1", cwd: $d}' | bash "$HOOK"; }
check "chain guard covers only the session that armed it" 'in_session chain-1 | grep -q "\"deny\"" && [ -z "$(in_session other)" ]'
check "PR hook is silent only in the chain's own session" '[ -z "$(pr_in_session chain-1)" ] && pr_in_session other | grep -q check-pr'
bash "$RUN" off fix-flake >/dev/null

echo "# unattended contract"
for s in check-pr deliver fetch-ticket implement pr-feedback review; do
  check "$s Unattended links the shared definition" 'f=$PLUGIN/skills/'"$s"'/SKILL.md; [ '"$s"' = implement ] && f=$PLUGIN/skills/implement/modes/unattended.md; grep -qE "sdlc/(SKILL|autonomous)\.md#unattended-runs" "$f"'
done
check "typed-only stc-mode alias has a never row" 'row stc-mode | grep -qE "^\| stc-mode \| never \|"'
check "routing has no row for the removed sdlc-factory skill" '! row sdlc-factory >/dev/null'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
