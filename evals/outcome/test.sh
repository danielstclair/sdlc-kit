#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329,SC2013,SC2015
set -uo pipefail
export OUTCOME_ALLOW_WORKSPACE_ACCEPT=1 OUTCOME_UNSAFE_HOST_SCORE=1

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
OUTCOME="$PLUGIN/evals/outcome"
RUN="$OUTCOME/run.sh"
T="$(mktemp -d)"
export PLUGIN OUTCOME RUN
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

cell() { awk -F'|' -v c="$1" -v a="$2" -v n="$3" '
  function trim(s) { gsub(/^ +| +$/, "", s); return s }
  trim($2) == c && trim($3) == a { print trim($n) }' "$4"; }

echo "# cases subcommand"
check "run.sh exists and is executable" '[ -x $RUN ]'
slugs="$(for d in "$OUTCOME"/*/; do [ -f "$d/prompt.md" ] && basename "$d"; done | LC_ALL=C sort)"
check "cases lists slugs with a prompt.md, one per line, sorted" '[ -n "$slugs" ] && [ "$(bash $RUN cases)" = "$slugs" ]'
check "every listed case has a prompt.md" '[ -x $RUN ] && bash $RUN cases | while read -r c; do [ -f "$OUTCOME/$c/prompt.md" ] || echo "$c"; done | wc -l | grep -qx " *0"'
check "unknown subcommand exits 2 with usage on stderr" 'bash $RUN bogus >$T/o 2>$T/e; rc=$?; [ $rc -eq 2 ] && [ -s $T/e ] && [ ! -s $T/o ]'
check "no subcommand exits 2" 'bash $RUN >/dev/null 2>&1; [ $? -eq 2 ]'

echo "# score subcommand"
mk_ws() {
  local ws="$1" verdict="$2"
  mkdir -p "$ws/.outcome"
  case "$verdict" in
    pass) printf '#!/usr/bin/env bash\n[ -f marker ]\n' > "$ws/.outcome/accept.sh"; touch "$ws/marker"; chmod +x "$ws/.outcome/accept.sh" ;;
    fail) printf '#!/usr/bin/env bash\n[ -f marker ]\n' > "$ws/.outcome/accept.sh"; chmod +x "$ws/.outcome/accept.sh" ;;
    missing) ;;
  esac
}
usage_line() { jq -cn --arg id "$1" --argjson i "$2" --argjson r "$3" --argjson c "$4" --argjson o "$5" '{message: {id: $id, usage: {input_tokens: $i, cache_read_input_tokens: $r, cache_creation_input_tokens: $c, output_tokens: $o}, content: []}}'; }
ask_line() { jq -cn --arg id "$1" --arg tu "$2" '{message: {id: $id, usage: {input_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0, output_tokens: 0}, content: [{type: "tool_use", id: $tu, name: "AskUserQuestion", input: {}}, {type: "tool_use", id: ($tu + "b"), name: "Bash", input: {}}]}}'; }

W="$T/w"
mkdir -p "$W"
entries=()
add() { entries+=("$(jq -cn --arg c "$1" --arg a "$2" --argjson r "$3" --arg w "$4" --arg t "$5" '{case: $c, arm: $a, run: $r, workspace: $w, transcript: $t}')"); }

mk_ws "$W/a-with-1" pass; mk_ws "$W/a-with-2" pass; mk_ws "$W/a-with-3" fail
mk_ws "$W/a-without-1" fail; mk_ws "$W/a-without-2" fail; mk_ws "$W/a-without-3" missing
{ usage_line m1 10 20 30 40; usage_line m1 10 20 30 40; ask_line m2 t1; } > "$W/a-with-1.jsonl"
{ usage_line m1 100 100 50 50; ask_line m2 t1; } > "$W/a-with-2.jsonl"
{ usage_line m1 100 0 0 50; usage_line m2 50 25 25 0; echo "not json"; ask_line m3 t1; } > "$W/a-with-3.jsonl"
for n in 1 2 3; do { usage_line m1 "$((1000 + n))" 0 0 0; ask_line m2 t1; ask_line m3 t2; } > "$W/a-without-$n.jsonl"; done
for n in 1 2 3; do add alpha with "$n" "$W/a-with-$n" "$W/a-with-$n.jsonl"; add alpha without "$n" "$W/a-without-$n" "$W/a-without-$n.jsonl"; done

mk_ws "$W/b-with-1" pass; mk_ws "$W/b-with-2" pass; mk_ws "$W/b-with-3" pass
mk_ws "$W/b-without-1" fail; mk_ws "$W/b-without-2" fail; mk_ws "$W/b-without-3" fail
for n in 1 2 3; do
  usage_line m1 "$((n * 100))" 0 0 0 > "$W/b-with-$n.jsonl"
  usage_line m1 7 0 0 0 > "$W/b-without-$n.jsonl"
  add beta with "$n" "$W/b-with-$n" "$W/b-with-$n.jsonl"
  add beta without "$n" "$W/b-without-$n" "$W/b-without-$n.jsonl"
done

jq -cn --argjson e "$(printf '%s\n' "${entries[@]}" | jq -cs .)" '{cases: $e}' > "$T/eval.json"
bash "$RUN" score "$T/eval.json" "$T/out.md" >"$T/score.out" 2>"$T/score.err"
rc=$?
check "score exits 0" '[ $rc -eq 0 ]'
check "score writes the output file" '[ -s $T/out.md ]'
check "header has the six columns" 'grep -E "^\| *case *\| *arm *\| *runs *\| *pass rate *\| *median tokens *\| *interventions *\|" $T/out.md >/dev/null'
check "table has a separator row" 'grep -E "^\|[ :-]*-+[ :|-]*$" $T/out.md >/dev/null'
check "one row per case per arm" '[ "$(grep -cE "^\| *(alpha|beta) *\| *(with|without) *\|" $T/out.md)" = 4 ]'
check "runs column counts entries" '[ "$(cell alpha with 4 $T/out.md)" = 3 ] && [ "$(cell beta without 4 $T/out.md)" = 3 ]'
check "pass rate counts accept.sh exit 0 as k/n" '[ "$(cell alpha with 5 $T/out.md)" = "2/3" ] && [ "$(cell beta with 5 $T/out.md)" = "3/3" ]'
check "failing and missing accept.sh both count as fail" '[ "$(cell alpha without 5 $T/out.md)" = "0/3" ] && [ "$(cell beta without 5 $T/out.md)" = "0/3" ]'
check "accept.sh runs with cwd at the workspace" '[ "$(cell alpha with 5 $T/out.md)" = "2/3" ]'
check "median tokens sums all four usage fields, dedupes by message id, skips junk" '[ "$(cell alpha with 6 $T/out.md)" = 250 ]'
check "median tokens across runs" '[ "$(cell beta with 6 $T/out.md)" = 200 ] && [ "$(cell beta without 6 $T/out.md)" = 7 ]'
check "median is the middle run" '[ "$(cell alpha without 6 $T/out.md)" = 1002 ]'
check "interventions count AskUserQuestion tool_use blocks only (per run or total)" 'w="$(cell alpha with 7 $T/out.md)"; wo="$(cell alpha without 7 $T/out.md)"; { [ "$w" = 1 ] || [ "$w" = 3 ]; } && { [ "$wo" = 2 ] || [ "$wo" = 6 ]; } && [ "$(cell beta with 7 $T/out.md)" = 0 ]'
check "no Preliminary when every case has 3 runs" '[ -s $T/out.md ] && ! grep -q Preliminary $T/out.md'

mk_ws "$W/d-with-1" pass; ask_line m1 t1 > "$W/d-with-1.jsonl"
mkdir -p "$W/d-with-1/subagents"; ask_line m9 t9 > "$W/d-with-1/subagents/locked.jsonl"; chmod 000 "$W/d-with-1/subagents/locked.jsonl"
jq -cn --arg w "$W/d-with-1" '{cases: [{case: "delta", arm: "with", run: 1, workspace: $w, transcript: ($w + ".jsonl")}]}' > "$T/locked.json"
bash "$RUN" score "$T/locked.json" "$T/locked.md" >/dev/null 2>&1
check "an unreadable subagent transcript keeps the run's record and its readable asks" '[ "$(cell delta with 4 $T/locked.md)" = 1 ] && [ "$(cell delta with 7 $T/locked.md)" = 1 ]'

mk_ws "$W/c-with-1" pass; usage_line m1 1 1 1 1 > "$W/c-with-1.jsonl"
mk_ws "$W/c-without-1" fail; usage_line m1 1 1 1 1 > "$W/c-without-1.jsonl"
jq -cn --argjson e "$(printf '%s\n' "${entries[@]}" | jq -cs .)" \
  --argjson c "$(jq -cn --arg w "$W" '[{case: "gamma", arm: "with", run: 1, workspace: ($w + "/c-with-1"), transcript: ($w + "/c-with-1.jsonl")}, {case: "gamma", arm: "without", run: 1, workspace: ($w + "/c-without-1"), transcript: ($w + "/c-without-1.jsonl")}]')" \
  '{cases: ($e + $c)}' > "$T/eval2.json"
bash "$RUN" score "$T/eval2.json" "$T/out2.md" >/dev/null 2>&1
check "Preliminary appears when any case has fewer than 3 runs" 'grep -q Preliminary $T/out2.md'
check "short case still scored" '[ "$(cell gamma with 5 $T/out2.md)" = "1/1" ] && [ "$(cell gamma with 6 $T/out2.md)" = 4 ]'
check "full cases unaffected by a short one" '[ "$(cell alpha with 5 $T/out2.md)" = "2/3" ]'

echo "# case scaffolds"
shopt -s nullglob
cases=("$OUTCOME"/*/prompt.md)
[ "${#cases[@]}" -gt 0 ] && [ -f "${cases[0]}" ] || cases=()
check "at least 5 outcome cases" '[ ${#cases[@]} -ge 5 ]'
fm() { awk '/^---$/{n++; next} n==1' "$1/prompt.md"; }
for p in ${cases[@]+"${cases[@]}"}; do
  d="$(dirname "$p")"; s="$(basename "$d")"
  script="$(sed -n 's/^[[:space:]]*scaffold_script:[[:space:]]*//p' "$d/case.yaml" 2>/dev/null | head -1 | tr -d "\"'")"
  check "$s: case.yaml names scaffold_script" '[ -n "$script" ]'
  check "$s: scaffold_script is an executable file in the case dir" '[ -n "$script" ] && [ -x "$d/$script" ] && [ "$(dirname "$d/$script")" = "$d" ]'
  ws="$T/scaf-$s"
  mkdir -p "$ws"
  [ -n "$script" ] && [ -x "$d/$script" ] && (cd "$T" && "$d/$script" "$ws" >/dev/null 2>&1)
  check "$s: scaffold produces a git repo" 'git -C $ws rev-parse --git-dir >/dev/null 2>&1'
  check "$s: scaffold has LOCAL-1 ticket with status: todo" '[ -f $ws/.sdlc/tickets/LOCAL-1.md ] && front="$(awk "/^---\$/{n++; next} n==1" $ws/.sdlc/tickets/LOCAL-1.md)" && grep -qE "^status: *todo\$" <<<"$front"'
  check "$s: scaffold leaves no .outcome in the workspace" '[ ! -e $ws/.outcome ]'
  check "$s: host-side accept.sh exists and is executable" '[ -x $d/accept.sh ]'
  check "$s: accept.sh fails on the fresh scaffold" '[ -x $d/accept.sh ] && ! $d/accept.sh $ws >/dev/null 2>&1'
done

echo
[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
