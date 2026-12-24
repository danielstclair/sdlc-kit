#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

GATHER="$(cd "$(dirname "$0")" && pwd)/gather.sh"
T="$(mktemp -d)"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

# A PATH with the system tools but never gh or sous (CI runners ship gh in /usr/bin).
mkdir -p "$T/sys"
ln -s "$(command -v jq)" "$T/sys/jq"
for f in /usr/bin/* /bin/*; do
  case "${f##*/}" in gh|sous) continue ;; esac
  [ -e "$T/sys/${f##*/}" ] || ln -s "$f" "$T/sys/${f##*/}"
done
export HOME="$T/home" PATH="$T/sys" SDLC_FACTORY_HOME="$T/factory" AGENT_TEAM_HOME="$T/team"
unset DAILY_TRIAGE_PLANNING_DIR
mkdir -p "$HOME" "$T/empty" "$SDLC_FACTORY_HOME/stage" "$SDLC_FACTORY_HOME/runs"
run() { (cd "${1:-$T/empty}" && bash "$GATHER"); }

echo "# no sous, no planning dir"
out=$(run)
check "exits 0" 'run >/dev/null'
check "sous skipped" 'grep -q "^SKIP sous: not on PATH" <<<"$out"'
check "planning skipped" 'grep -q "^SKIP planning:" <<<"$out"'
check "generated_at is ISO 8601 with offset" 'grep -Eq "^generated_at [0-9-]{10}T[0-9:]{8}[+-][0-9]{2}:[0-9]{2}$" <<<"$out"'

echo "# sdlc-factory"
echo needs-you > "$SDLC_FACTORY_HOME/stage/ABC-1"
echo '{"ended": 1796243888.2, "blockers": [{"blocker": "denied: Bash", "fix": "allow it"}]}' > "$SDLC_FACTORY_HOME/runs/ABC-1.json"
echo implementing > "$SDLC_FACTORY_HOME/stage/ABC-2"
out=$(run)
check "ended run shows its end date and first blocker" 'grep -q "^ABC-1 | needs-you | ended 2026-12-0[12] | - | - | denied: Bash$" <<<"$out"'
check "run without a runs file is live" 'grep -q "^ABC-2 | implementing | live | - | - | -$" <<<"$out"'

check "factory off by default" 'grep -q "^factory: off$" <<<"$out"'
echo queued > "$SDLC_FACTORY_HOME/stage/ABC-3"; printf 'ABC-3\t/r\tfactory\n' > "$SDLC_FACTORY_HOME/queue"
check "a queued ticket is parked while the factory is off" 'grep -q "^ABC-3 | queued | parked |" <<<"$(run)"'
echo on > "$SDLC_FACTORY_HOME/mode"
check "and live while it is on" 'out=$(run); grep -q "^factory: on$" <<<"$out" && grep -q "^ABC-3 | queued | live |" <<<"$out"'
echo draining > "$SDLC_FACTORY_HOME/mode"; printf 'A-1\nA-2\nA-3\n' > "$SDLC_FACTORY_HOME/strikes"
check "a factory that drained itself says why" 'grep -q "^factory: draining after 3 tickets in a row needed you: A-1 A-2 A-3$" <<<"$(run)"'
mkdir -p "$T/pots/.claude"; git init -q "$T/pots"; git -C "$T/pots" remote add origin git@github.com:org/pots.git
echo '{"tracker":"sous","sous":{"project":"POT"}}' > "$T/pots/.claude/sdlc.json"; echo "$T/pots" > "$SDLC_FACTORY_HOME/watch"
check "watched repos are listed with their tracker" 'grep -q "^watching org/pots | sous | POT$" <<<"$(run)"'
rm "$SDLC_FACTORY_HOME/watch" "$SDLC_FACTORY_HOME/mode" "$SDLC_FACTORY_HOME/strikes" "$SDLC_FACTORY_HOME/queue" "$SDLC_FACTORY_HOME/stage/ABC-3"

echo "# github issues"
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ -n "${GH_FAIL:-}" ] && { echo "gh: not logged in" >&2; exit 4; }
[ "$1 $2" = "search issues" ] || exit 1
while [ $# -gt 0 ] && [ "$1" != --jq ]; do shift; done
echo '[{"number":42,"title":"Fix login","url":"https://github.com/o/r/issues/42","repository":{"nameWithOwner":"o/r"},"labels":[{"name":"bug"},{"name":"p1"}],"updatedAt":"2026-12-08T10:00:00Z"},{"number":7,"title":"Docs","url":"https://github.com/o/s/issues/7","repository":{"nameWithOwner":"o/s"},"labels":[],"updatedAt":"2026-12-01T10:00:00Z"}]' | jq -r "$2"
EOF
chmod +x "$T/bin/gh"
check "gh missing: issues skipped" 'grep -q "^SKIP github issues: gh not on PATH" <<<"$out"'
out=$(PATH="$T/bin:$PATH" run)
check "issues listed compactly" 'grep -q "^GH-42 | o/r | 2026-12-08 | bug,p1 | https://github.com/o/r/issues/42 | Fix login$" <<<"$out" && grep -q "^GH-7 | o/s | 2026-12-01 |  | https://github.com/o/s/issues/7 | Docs$" <<<"$out"'
out=$(GH_FAIL=1 PATH="$T/bin:$PATH" run)
check "gh failure: issues skipped" 'grep -q "^SKIP github issues: gh: not logged in" <<<"$out"'
check "gh failure: exits 0" 'GH_FAIL=1 PATH="$T/bin:$PATH" run >/dev/null'

echo "# sous tasks"
cat > "$T/bin/sous" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  projects) echo '[{"key":"POT","jira":null,"lanes":[{"name":"Next","status":"todo"}]}]' ;;
  tasks) echo '[{"id":"POT-1","type":"task","lane":"Next","status":"todo","priority":"high","labels":["chore","factory-ready"],"title":"Glaze"}]' ;;
  *) echo '[]' ;;
esac
EOF
chmod +x "$T/bin/sous"
out=$(PATH="$T/bin:$PATH" run)
check "sous tasks show their labels" 'grep -q "^POT-1 | task | Next/todo | - | high | - | chore,factory-ready | Glaze$" <<<"$out"'

echo "# planning dir"
P="$T/plan"
mkdir -p "$P/now" "$P/plans" "$P/weekly"
printf '# Todo\n\n## This Week\n- [ ] open one\n- [x] closed one\n  - [ ] nested open\n\n## Done\n- [ ] old section\n' > "$P/now/todo.md"
printf '| Who | Topic | Status |\n|---|---|---|\n| Ann | waiting row | Waiting |\n| Bob | finished row | Done |\n' > "$P/now/follow-ups.md"
printf '## Committed — Q1\n### [X-1](u) — old plan item · Nov 2–6\n## Deferred\n' > "$P/plans/2026-Q4-plan.md"
printf '## Committed — Q2\n### [X-2](u) — current item · Dec 7–16 (1.5w)\n🔄 **In Work** — moving\n### [X-3](u) — no status\nDriver · Flow → Pillar\n## Deferred → Q3\n### [X-4](u) — deferred item\n' > "$P/plans/2027-Q1-plan.md"
printf '## Shipped\n- a\n## Blockers\n- none\n## Next Week\n- next thing\n' > "$P/weekly/2026-W01.md"
out=$(run "$P")
check "planning found from the current dir" '! grep -q "^SKIP planning" <<<"$out"'
check "todo keeps open items of the first section" 'grep -q "^- \[ \] open one$" <<<"$out" && grep -q "nested open" <<<"$out" && ! grep -q "closed one\|old section" <<<"$out"'
check "follow-ups drop Done rows" 'grep -q "waiting row" <<<"$out" && ! grep -q "finished row" <<<"$out"'
check "newest plan without a calendar" 'grep -q "^=== plan 2027-Q1-plan.md" <<<"$out"'
check "plan keeps status lines, drops driver lines and Deferred" 'grep -q "In Work" <<<"$out" && ! grep -q "Driver" <<<"$out" && ! grep -q "deferred item" <<<"$out"'
check "weekly keeps Blockers and Next Week only" 'grep -q "next thing" <<<"$out" && ! grep -q "^## Shipped" <<<"$out"'

days() { date -v"$1"d '+%b %d, %Y' 2>/dev/null || date -d "$1 days" '+%b %d, %Y'; }
printf '| `2026-Q4` | P1 | %s | %s | 12 |\n' "$(days -10)" "$(days +10)" > "$P/CLAUDE.md"
out=$(DAILY_TRIAGE_PLANNING_DIR="$P" run)
check "calendar table picks today's plan" 'grep -q "^=== plan 2026-Q4-plan.md (fiscal quarter from CLAUDE.md: 2026-Q4)" <<<"$out"'
check "DAILY_TRIAGE_PLANNING_DIR works from any dir" 'grep -q "old plan item" <<<"$out"'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
