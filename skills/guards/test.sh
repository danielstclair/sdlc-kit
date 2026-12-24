#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
SW="$PLUGIN/skills/guards/guards.sh"
T="$(mktemp -d)"
export PLUGIN SW T SDLC_GUARD_DIR="$T/guard" SDLC_KIT_HOME="$T/kit" PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID SDLC_MERGE_GATE SDLC_ASKS_LEDGER
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin" "$T/repo/.claude"
git -C "$T/repo" init -q -b main
git -C "$T/repo" remote add origin https://github.com/example-org/demo-app.git
git -C "$T/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$T/repo" switch -q -c team/x
echo '{"permissions":{"deny":["Bash(rm -rf *)"]}}' > "$T/repo/.claude/settings.json"
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
touch "$T/gh-called"
case "$*" in
  "pr view"*) echo '{"number":7,"url":"https://github.com/example-org/demo-app/pull/7","headRefOid":"aaa1","baseRefName":"main"}' ;;
  *branches/*) echo false ;;
  "api repos/example-org/demo-app --jq"*) echo main ;;
esac
STUB
chmod +x "$T/bin/gh"

payload() { jq -cn --arg c "$1" --arg d "$T/repo" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}'; }
run() { payload "$1" | bash "$PLUGIN/skills/sdlc/guard.sh"; }
edit() { jq -cn --arg p "$T/repo/$1" --arg d "$T/repo" '{tool_name:"Edit",tool_input:{file_path:$p},cwd:$d}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
gate() { payload "gh pr merge 7" | bash "$PLUGIN/skills/sdlc/merge-gate.sh"; }
sw() { bash "$SW" "$@"; }
state() { sw status | awk -v g="$1" '$1 == g { print $2 }'; }
denied() { grep -q '"deny"'; }
allowed() { [ -z "$(cat)" ]; }

echo "# defaults"
check "merge-time guards start off, run guards start on" '[ "$(state asks)$(state review)" = offoff ] && [ "$(state merge)$(state pr)$(state push)$(state rebase)$(state files)$(state rules)" = onononononon ]'
check "an attended merge passes without a GitHub call" 'gate | allowed && [ ! -e $T/gh-called ]'
check "run guards stay silent with no run armed" 'run "git push --force" | allowed && run "git rebase main" | allowed'

echo "# switching"
check "off all / on all" 'sw off all >/dev/null && ! sw status | awk "{print \$2}" | grep -qx on && sw on all >/dev/null && ! sw status | awk "{print \$2}" | grep -qx off'
check "reset goes back to the defaults" 'sw reset >/dev/null && [ "$(state asks)$(state push)" = offon ]'
check "several at once" 'sw on asks review >/dev/null && [ "$(state asks)$(state review)" = onon ]'
check "an unknown guard is refused and changes nothing" 'sw reset >/dev/null; ! sw on review nope 2>/dev/null && [ "$(state review)" = off ]'
check "bad usage exits 2" 'sw sideways 2>/dev/null; [ $? = 2 ] && { sw on 2>/dev/null; [ $? = 2 ]; }'

check "a profile clears the switches it decides, and only those" 'sw on rebase files rules review >/dev/null; sw strict >/dev/null; [ ! -e $T/kit/guards/rebase ] && [ ! -e $T/kit/guards/files ] && [ ! -e $T/kit/guards/rules ] && [ "$(state review)" = on ]'
check "reset goes back to the relaxed profile" 'sw status | grep -q "^profile strict" && sw reset | grep -q "^profile relaxed"'

echo "# merge-time guards are independent"
sw on review >/dev/null
check "review alone denies an unreviewed merge" 'gate | grep -q "no review"'
echo '{"words":"never merge","kind":"prohibition","actions":["merge"]}' | bash "$PLUGIN/skills/sdlc/asks.sh" add --dir "$T/repo" >/dev/null
check "review alone ignores the ledger" 'gate | grep -q "no review" && ! gate | grep -q "never merge"'
sw reset >/dev/null; sw on asks >/dev/null
check "asks alone denies on the ledger" 'gate | grep -q "never merge"'
sw reset >/dev/null

echo "# run guards are independent"
bash "$PLUGIN/skills/agent-team/away.sh" on x "$T/repo" >/dev/null
only_off() {
  local call=$1 guard=$2 probe=$3 c g p
  sw reset >/dev/null
  "$call" "$probe" | denied || return 1
  sw off "$guard" >/dev/null
  "$call" "$probe" | allowed || return 1
  for other in "run|merge|gh pr merge 7" "run|pr|gh pr create" "run|push|git push" "run|rebase|git rebase main" "edit|files|.env" "run|rules|rm -rf x"; do
    IFS='|' read -r c g p <<<"$other"
    [ "$g" = "$guard" ] || "$c" "$p" | denied || return 1
  done
}
check "merge" 'only_off run merge "gh pr merge 7"'
check "pr" 'only_off run pr "gh pr create"'
check "push" 'only_off run push "git push"'
check "push covers force pushes" 'only_off run push "git push --force origin x"'
check "rebase" 'only_off run rebase "git rebase main"'
check "files" 'only_off edit files .env'
check "files covers workflows" 'only_off edit files .github/workflows/ci.yml'
check "rules" 'only_off run rules "rm -rf x"'

echo "# a run cannot loosen its own guards"
check "off and reset are denied while a run is armed" 'sw reset >/dev/null; run "bash $SW off all" | denied && run "bash \"$SW\" reset" | denied'
check "still denied with every guard off" 'sw off all >/dev/null; run "bash $SW reset" | denied'
check "on and status pass" 'run "bash $SW on all" | allowed && run "bash $SW status" | allowed'
check "with no run armed, off passes" 'bash $PLUGIN/skills/agent-team/away.sh off x >/dev/null; run "bash $SW off all" | allowed'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
