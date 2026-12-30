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
check "skill and critic name the same axes" '! for a in accessibility control fit clarity speed craft delight brief; do grep -qF "\`$a\`" $SKILL && grep -qF "\"$a\":" $CLAUDE_CRITIC || echo $a; done | grep -q .'
check "the served fixture holds only the page" '[ "$(ls -A $FIXTURE)" = index.html ]'
check "the fixture gives no hint of its flaws" '! grep -qiE "<!--|flaw|planted|trap|contrast|bug|broken|critic" $FIXTURE/index.html'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
