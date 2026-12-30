#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

KIT="$(cd "$(dirname "$0")/../.." && pwd)"
CLAUDE_CRITIC="$KIT/.claude-plugin/agents/design-critic.md"
AGY_CRITIC="$KIT/agents/design-critic.md"
SKILL="$KIT/skills/design-loop/SKILL.md"
FIXTURE="$KIT/evals/design-critic/fixture"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

check "the critic can't edit files or run commands" '! grep -E "^tools:" $CLAUDE_CRITIC | grep -qwE "Bash|Write|Edit" && ! grep -qE "^  - (run_command|write_file|edit_file)$" $AGY_CRITIC'
check "the critic is not told a target grade or a loop" '! sed "s/design-loop//g" $CLAUDE_CRITIC | grep -qiE -- "--min|--rounds|threshold|\bloop\b|confirmation"'
check "what no tool can test is a limit, not an unproven check that blocks every pass" 'grep -qF "is not a check: name it under limits" $CLAUDE_CRITIC && grep -qF "is not a check: name it under limits" $AGY_CRITIC'
run=$(mktemp -d)
echo old > "$run/old"; echo new > "$run/new"
for i in $(seq 40); do bash "$KIT/skills/design-loop/blind-pair.sh" make "$run" "$i" "$run/old" "$run/new"; done
side_of_new() { if [ "$(cat "$run/pairs/$1-A.png")" = new ]; then echo A; else echo B; fi; }
winner() { bash "$KIT/skills/design-loop/blind-pair.sh" winner "$run" "$1" "$2" 2>/dev/null; }
sides=$(for i in $(seq 40); do side_of_new "$i"; done | sort -u | tr -d "\n")
wrong=$(for i in $(seq 40); do s=$(side_of_new "$i"); o=$([ "$s" = A ] && echo B || echo A); [ "$(winner "$i" "$s") $(winner "$i" "$o") $(winner "$i" tie)" = "new old tie" ] || echo "$i"; done)
check "the new screenshot lands on either side" '[ "$sides" = AB ]'
check "a verdict maps back to new, old or tie" '[ -z "$wrong" ]'
check "a verdict that is not A, B or tie is refused" '! winner 1 C'
check "the folder the critic reads holds only the images" '[ "$(find "$run/pairs" -type f ! -name "*.png" | wc -l | tr -d " ")" = 0 ]'
rm -rf "$run"
check "skill and critic name the same axes" '! for a in accessibility control fit clarity speed craft delight brief; do grep -qF "\`$a\`" $SKILL && grep -qF "\"$a\":" $CLAUDE_CRITIC || echo $a; done | grep -q .'
check "the served fixture holds only the page" '[ "$(ls -A $FIXTURE)" = index.html ]'
check "the fixture gives no hint of its flaws" '! grep -qiE "<!--|flaw|planted|trap|contrast|bug|broken|critic" $FIXTURE/index.html'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
