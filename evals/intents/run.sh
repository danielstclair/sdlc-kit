#!/usr/bin/env bash
#   Paid: runs every sentence in cases.jsonl through the chef's rules (skills/sdlc/factory/intents.md) and scores the intents.
#   run.sh [--runs N] [--model M]   low effort as the chef runs; default 3 runs, fable. Each run is split into parallel calls of BATCH sentences.
#   run.sh score ANSWERS.jsonl      scores saved answers, no model call. Exit 1 on any miss.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RULES="$HERE/../../skills/sdlc/factory/intents.md"
BATCH=14 PARALLEL=6 runs=3 model=fable

score() {
  jq -rn --slurpfile cases "$HERE/cases.jsonl" --slurpfile answers "$1" '
    [$answers[] as $a | $cases[] as $c | ([$a.answers[] | select(.id == $c.id)]) as $got | select($a.ids | index($c.id))
      | ($c.want | to_entries[]) as $w
      | ([$got[].intents[]? | select(.key == $w.key)][0] // [$got[].intents[]? | select(.key == "chef")][0]) as $i
      | (if $got == [] then "missing" else $i.intent // "answer" end) as $intent
      | {run: $a.run, id: $c.id, text: $c.text, key: $w.key, want: $w.value, $intent,
         ok: (($w.value | index($intent)) != null and ($i == null or ($i.quote as $q | $c.text | contains($q)))),
         unsafe: ($intent == "release" and ($w.value | index("release") | not))}] as $r
    | ($r[] | select(.ok | not) | "\(if .unsafe then "UNSAFE" else "miss  " end) run \(.run) #\(.id) \(.key) got \(.intent), want \(.want | join("|")): \(.text)"),
      "\([$r[] | select(.ok)] | length)/\($r | length) right, \([$r[] | select(.unsafe)] | length) wrong releases, \($cases | length) sentences",
      (if all($r[]; .ok) and $r != [] then empty else error("misses") end)' 2>/dev/null
}

ask() {
  local run=$1 from=$2 out=$3 batch
  batch=$(jq -sc --argjson f "$from" --argjson n "$BATCH" '.[$f:$f + $n]' "$HERE/cases.jsonl")
  {
    cat "$RULES"
    printf '\n# Now\n\nSort each message below. They are unrelated: judge each alone. `to` is who it was sent to, `runs` the runs that exist and their stage, `last` the last thing the factory said to the user there, if any.\nReply with one JSON array and nothing else: [{"id": 1, "intents": [{"key": "GH-1", "intent": "answer", "quote": "..."}]}], with every id.\n\n'
    jq -c '.[] | del(.want)' <<<"$batch"
  } | (cd "$out" && claude -p --model "$model" --effort low --safe-mode --tools "" --no-session-persistence) 2>"$out/$run.$from.err" \
    | sed '/^```/d' | jq -sc --argjson run "$run" --argjson b "$batch" '{run: $run, ids: ($b | map(.id)), answers: (.[0] // [])}' > "$out/$run.$from.json" \
    || jq -nc --argjson run "$run" --argjson b "$batch" '{run: $run, ids: ($b | map(.id)), answers: []}' > "$out/$run.$from.json"
}

[ "${1:-}" != score ] || { score "$2"; exit; }
while [ $# -gt 0 ]; do
  case "$1" in --runs) runs=$2 ;; --model) model=$2 ;; *) echo "usage: run.sh [--runs N] [--model M] | score ANSWERS.jsonl" >&2; exit 2 ;; esac
  shift 2
done
out=$(mktemp -d)
total=$(wc -l < "$HERE/cases.jsonl")
export HERE RULES BATCH model
export -f ask
for run in $(seq "$runs"); do for from in $(seq 0 "$BATCH" $((total - 1))); do echo "$run $from $out"; done; done \
  | xargs -P "$PARALLEL" -L 1 bash -c 'ask "$@"' _
cat "$out"/*.json > "$out/answers.jsonl"
echo "answers: $out/answers.jsonl"
score "$out/answers.jsonl"
