#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329,SC2013,SC2015
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
RUN="$PLUGIN/skills/stc-mode/run.sh"
GUARD="$PLUGIN/skills/sdlc/guard.sh"
STAGE="$PLUGIN/skills/sdlc/stage.sh"
ROUTING="$PLUGIN/skills/stc-mode/routing.md"
T="$(mktemp -d)"
export PLUGIN RUN GUARD SDLC_GUARD_DIR="$T/guard" SDLC_KIT_HOME="$T/kit"
G="$SDLC_GUARD_DIR"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

echo "# routing table"
row() { grep -E "^\| $1 \|" "$ROUTING"; }
for d in "$PLUGIN"/skills/*/; do
  s="$(basename "$d")"
  [ -f "$d/SKILL.md" ] && [ "$s" != stc-mode ] || continue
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
  [ "$s" != stc-mode ] && typed_only "$s" || continue
  check "typed-only $s is a never row" 'row '"$s"' | grep -qE "^\| [a-z-]+ \| never \|"'
done

git -C "$T" init -q -b main a
git -C "$T/a" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$T" init -q -b main b
A="$(cd "$T/a" && pwd -P)" B="$(cd "$T/b" && pwd -P)"
git -C "$A" switch -q -c stc-mode/fix-flake
g() { jq -cn --arg c "$1" --arg d "${2:-$A}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$GUARD"; }
e() { jq -cn --arg p "$1" --arg d "$A" '{tool_name: "Edit", tool_input: {file_path: $p}, cwd: $d}' | bash "$GUARD"; }

echo "# run.sh"
check "on prints the marker" '[ "$(bash $RUN on fix-flake $A)" = "$G/stc-mode-fix-flake.run" ]'
check "marker holds the common dir" '[ "$(cat $G/stc-mode-fix-flake.run)" = "$A/.git" ]'
check "on with a non-repo exits 1" '! bash $RUN on x $T >/dev/null 2>&1'
check "dir prints the state dir" '[ "$(bash $RUN dir fix-flake)" = "$T/kit/stc-mode/fix-flake" ]'
check "log appends a line" 'bash $RUN log fix-flake 1 review fork sonnet ok 1200 && jq -e ".run==\"fix-flake\" and .step==1 and .mode==\"fork\" and .tokens==1200" $T/kit/stc-mode-runs.jsonl >/dev/null'
check "log without tokens → null" 'bash $RUN log fix-flake 2 check-pr inline session ok && tail -1 $T/kit/stc-mode-runs.jsonl | jq -e ".tokens==null" >/dev/null'
check "log rejects a bad mode" '! bash $RUN log fix-flake 3 x sideways haiku ok 2>/dev/null'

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
check "stage.sh marks the run away" 'bash $STAGE running fix-flake --recipe stc-mode && jq -e ".away==true and .recipe==\"stc-mode\"" $T/kit/runs/stc-mode-fix-flake.json >/dev/null'
out="$(bash "$RUN" off fix-flake)"
check "off prints denials" 'grep -q "merging a PR" <<<"$out"'
check "off removes the marker" '[ ! -f $G/stc-mode-fix-flake.run ] && [ ! -f $G/stc-mode-fix-flake.denied ]'
check "merge no longer guarded after off" '[ -z "$(g "gh pr merge 1")" ]'

echo "# unattended contract"
for s in check-pr deliver fetch-ticket implement pr-feedback review; do
  check "$s Unattended names stc-mode" 'sed -n "/^## Unattended/,/^## /p" $PLUGIN/skills/'"$s"'/SKILL.md | grep -q "stc-mode-<slug>.run"'
done

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
