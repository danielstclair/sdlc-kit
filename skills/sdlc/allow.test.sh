#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export DIR ASKS="$DIR/asks.sh" SDLC_KIT_HOME="$T/kit" SDLC_ASKS_LEDGER=mine PATH="$T/bin:$PATH"
unset SDLC_MERGE_GATE
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

mkdir -p "$T/bin" "$T/repo"
git -C "$T/repo" init -q
git -C "$T/repo" remote add origin https://github.com/example-org/demo-app.git
cd "$T/repo" || exit 1
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "pr view"*) echo "{\"number\":21,\"url\":\"https://github.com/example-org/demo-app/pull/21\",\"headRefOid\":\"$GATE_HEAD\",\"baseRefName\":\"feature\"}" ;;
  *branches/*) echo false ;;
  "api repos/"*) echo main ;;
esac
STUB
chmod +x "$T/bin/gh"
add() { jq -cn --arg w "$1" '{words: $w, kind: "prohibition", actions: ["push", "merge"]}' | bash "$ASKS" add; }
allow() { bash "$ASKS" allow "$1" merge example-org/demo-app#21 --sha aaa1 --evidence "release 21" 2>/dev/null; }
may() { bash "$ASKS" check "$1" "$2" --sha "$3"; }
gate() { jq -cn --arg d "$T/repo" '{tool_name:"Bash",tool_input:{command:"gh pr merge 21"},cwd:$d}' | GATE_HEAD=$1 bash "$DIR/merge-gate.sh"; }

bash "$DIR/../guards/guards.sh" on asks >/dev/null
echo "# asks.sh allow"
rule=$(add "Do not push or merge unless I ask")
check "a rule left to the user blocks until they ask" '! may merge example-org/demo-app#21 aaa1 >/dev/null && gate aaa1 | grep -q prohibited'
check "allow needs the user's words" '! bash $ASKS allow $rule merge example-org/demo-app#21 2>/dev/null'
check "their request passes that action on that PR at that head" 'allow $rule >/dev/null && may merge example-org/demo-app#21 aaa1 | grep -q "allowed: \"release 21\""'
check "the merge gate lets it through" '[ -z "$(gate aaa1)" ]'
check "a new head needs a new request" '! may merge example-org/demo-app#21 bbb2 >/dev/null && gate bbb2 | grep -q prohibited'
check "no other PR or action is covered" '! may merge example-org/demo-app#22 aaa1 >/dev/null && ! may push example-org/demo-app#21 aaa1 >/dev/null'
check "the rule stays open" 'bash $ASKS list | grep -q "unless I ask"'
flat=$(add "never merge")
check "a flat rule is refused, and still blocks" '! allow $flat && gate aaa1 | grep -q prohibited'
green=$(add "never merge without green CI")
check "a rule that waits on something else is refused" '! allow $green'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
