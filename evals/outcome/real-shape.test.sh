#!/usr/bin/env bash
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
RUN="$PLUGIN/evals/outcome/run.sh"
T="$(mktemp -d)"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

cell() { awk -F'|' -v c="$1" -v a="$2" -v n="$3" '
  function trim(s) { gsub(/^ +| +$/, "", s); return s }
  trim($2) == c && trim($3) == a { print trim($n) }' "$4"; }

mk_run() {
  local root="$1" verdict="$2" tokens="$3"
  mkdir -p "$root/out" "$root/work/.outcome"
  printf '#!/usr/bin/env bash\n[ -f marker ]\n' > "$root/work/.outcome/accept.sh"
  chmod +x "$root/work/.outcome/accept.sh"
  [ "$verdict" = pass ] && touch "$root/work/marker"
  jq -cn --argjson t "$tokens" '{message: {id: "m1", usage: {input_tokens: $t, cache_read_input_tokens: 0, cache_creation_input_tokens: 0, output_tokens: 0}, content: []}}' > "$root/out/trace.jsonl"
}

mk_run "$T/e-1" pass 10
mk_run "$T/e-2" fail 30
mk_run "$T/e-3" pass 99
printf '%s\n' '{"message":{"id":"x","usage":{"input_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":0},"content":[{"type":"tool_use","id":"q1","name":"AskUserQuestion","input":{}},{"type":"tool_use","id":"q1","name":"AskUserQuestion","input":{}}]}}' > "$T/e-2/out/trace.jsonl"

jq -n --arg a "$T/e-1/out/trace.jsonl" --arg b "$T/e-2/out/trace.jsonl" --arg c "$T/e-3/out/trace.jsonl" '
  {schemaVersion: 1, cases: [{name: "delta", arms: {
    with: [{tracePath: $a}, {tracePath: $b}],
    without: [{tracePath: $c}]}}]}' > "$T/real.json"

bash "$RUN" score "$T/real.json" "$T/out.md" >/dev/null 2>&1
check "real aggregate shape: arms with and without become rows" '[ "$(cell delta with 4 $T/out.md)" = 2 ] && [ "$(cell delta without 4 $T/out.md)" = 1 ]'
check "real aggregate shape: workspace found beside the trace" '[ "$(cell delta with 5 $T/out.md)" = "1/2" ] && [ "$(cell delta without 5 $T/out.md)" = "1/1" ]'
check "tokens from the trace, median of two runs rounds down" '[ "$(cell delta with 6 $T/out.md)" = 5 ]'
check "duplicate AskUserQuestion ids count once" '[ "$(cell delta with 7 $T/out.md)" = 1 ]'
check "short arm marks the table Preliminary" 'grep -q Preliminary $T/out.md'
check "score without an output path prints the table" 'bash $RUN score $T/real.json | grep -q "^| case "'
check "score on a missing file exits 1" 'bash $RUN score $T/nope.json >/dev/null 2>&1; [ $? -eq 1 ]'

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
