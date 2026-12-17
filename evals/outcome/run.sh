#!/usr/bin/env bash
set -uo pipefail
shopt -s nullglob

OUTCOME="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$OUTCOME/../.." && pwd)"
STC_RUN="$PLUGIN/skills/stc-mode/run.sh"
FIELD_SEP=$'\x1f'
MIN_RUNS=3

usage() {
  echo "usage: run.sh cases
       run.sh run [claude plugin eval options...]
       run.sh score <eval-result.json> [results.md]" >&2
  exit 2
}

list_cases() {
  local dir
  for dir in "$OUTCOME"/*/; do
    { [ -f "$dir/prompt.md" ] || [ -f "$dir/case.yaml" ]; } && basename "$dir"
  done | LC_ALL=C sort
}

run_entries() {
  jq -c '
    .cases[]
    | if has("arms") then
        .name as $case
        | .arms | to_entries[] | .key as $arm
        | .value | to_entries[]
        | {case: $case, arm: $arm, run: (.key + 1),
           workspace: (.value.workspace // .value.workDir // null),
           transcript: (.value.tracePath // .value.transcript // null)}
      else . end' "$1"
}

workspace_beside() {
  local trace="$1" root hit
  root="$(dirname "$(dirname "$trace")")"
  hit="$(find "$root" -maxdepth 3 -path '*/.outcome/accept.sh' 2>/dev/null | head -1)"
  [ -n "$hit" ] && dirname "$(dirname "$hit")"
}

accepted() {
  local ws="$1"
  [ -x "$ws/.outcome/accept.sh" ] || return 1
  (cd "$ws" && ./.outcome/accept.sh >/dev/null 2>&1)
}

tokens_of() {
  local transcript="$1" usage
  [ -f "$transcript" ] || { echo null; return; }
  usage="$("$STC_RUN" usage "$transcript" 2>/dev/null)" || { echo null; return; }
  jq -e '.input + .cache_read + .cache_write + .output' <<<"$usage" 2>/dev/null || echo null
}

asks_of() {
  local transcript="$1"
  [ -f "$transcript" ] || { echo 0; return; }
  jq -Rn '[inputs | fromjson? | .message.content[]? | select(.type? == "tool_use" and .name? == "AskUserQuestion") | .id] | unique | length' \
    "$transcript" "${transcript%.jsonl}"/subagents/*.jsonl 2>/dev/null || echo 0
}

score_run() {
  local case="$1" arm="$2" run="$3" ws="$4" transcript="$5" passed=false
  [ -n "$ws" ] || ws="$(workspace_beside "$transcript")"
  [ -n "$ws" ] && accepted "$ws" && passed=true
  jq -cn --arg case "$case" --arg arm "$arm" --argjson run "$run" --argjson pass "$passed" \
    --argjson tokens "$(tokens_of "$transcript")" --argjson asks "$(asks_of "$transcript")" \
    '{case: $case, arm: $arm, run: $run, pass: $pass, tokens: $tokens, asks: $asks}'
}

render_table() {
  jq -sr --argjson min "$MIN_RUNS" '
    def median: sort | length as $n
      | if $n == 0 then null
        elif $n % 2 == 1 then .[($n - 1) / 2]
        else ((.[$n / 2 - 1] + .[$n / 2]) / 2 | floor) end;
    group_by([.case, .arm])
    | map({case: .[0].case, arm: .[0].arm, runs: length,
           passed: (map(select(.pass)) | length),
           tokens: (map(.tokens | select(. != null)) | median),
           asks: (map(.asks) | add)}) as $rows
    | ($rows | map(select(.runs < $min)) | length > 0) as $short
    | (if $short then "**Preliminary**: some case has fewer than \($min) runs, so these numbers are noise-prone.\n\n" else "" end)
      + "| case | arm | runs | pass rate | median tokens | interventions |\n|---|---|---|---|---|---|\n"
      + ($rows | map("| \(.case) | \(.arm) | \(.runs) | \(.passed)/\(.runs) | \(.tokens // "n/a") | \(.asks) |") | join("\n"))
      + "\n"'
}

score() {
  local eval_json="$1" out="${2:-}" records body version
  [ -f "$eval_json" ] || { echo "run.sh: no eval result at $eval_json" >&2; exit 1; }
  records="$(mktemp)"
  while IFS="$FIELD_SEP" read -r case arm run ws transcript; do
    score_run "$case" "$arm" "$run" "$ws" "$transcript"
  done < <(run_entries "$eval_json" | jq -r --arg sep "$FIELD_SEP" \
    '[.case, .arm, .run, (.workspace // ""), (.transcript // "")] | map(tostring) | join($sep)') > "$records"
  version="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
  body="$(printf '# Outcome results\n\nPlugin sdlc-kit %s. Pass rate counts runs whose hidden acceptance test exits 0. Median tokens sums input, cache read, cache write and output across the main transcript and its subagents. Interventions is the total of AskUserQuestion calls across the runs.\n\n%s' \
    "${version:-unknown}" "$(render_table < "$records")")"
  rm -f "$records"
  if [ -n "$out" ]; then printf '%s\n' "$body" > "$out"; else printf '%s\n' "$body"; fi
}

run_suite() {
  local stamp out
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  out="$OUTCOME/results/$stamp"
  mkdir -p "$out"
  (cd "$PLUGIN" && claude plugin eval . --eval-dir evals/outcome --ablation with-without \
    --scaffold --keep-temp --threshold 0 --no-publish \
    --output-dir "$out" --json "$out/result.json" "$@") 2>&1 | tee "$out/eval.log"
  score "$out/result.json" "$OUTCOME/RESULTS.md"
}

case "${1:-}" in
  cases) list_cases ;;
  run) shift; run_suite "$@" ;;
  score)
    [ $# -ge 2 ] && [ $# -le 3 ] || usage
    score "$2" "${3:-}"
    ;;
  *) usage ;;
esac
