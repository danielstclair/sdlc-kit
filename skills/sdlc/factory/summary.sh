# shellcheck shell=bash
# What the factory did since it was last switched on, from its saved records, sourced by run.sh: how often each run went to
# a cook, how long it waited for an answer, what is still open, and the repos' own full checks run on this machine.
# $H/since is written by `on`.

summary() {
  local since checks
  since=$(cat "$H/since" 2>/dev/null) || { echo "no factory run to sum up"; return; }
  write_state
  checks=$(find "$CHECKS" -name '*.json' -exec cat {} + 2>/dev/null | jq -s --argjson since "$since" 'map(select((.at // 0) >= $since and (.results | type) == "array"))
    | {run: length, failed: (map(select(any(.results[]; .exit != 0))) | length)}')
  jq -r --argjson since "$since" --argjson checks "${checks:-null}" --slurpfile m "$H/messages.jsonl" '
    def minutes: . / 60 | floor | if . >= 60 then "\(. / 60 | floor)h \(. % 60)m" else "\(.)m" end;
    def asked($t): [$m[] | select(.key == $t.key and .dir == $t.dir and .at >= $since)];
    def waited($now): reduce .[] as $x ({open: null, total: 0};
        if $x.question then .open //= $x.at
        elif .open != null and ($x.from | IN("user", "chef")) then .total += $x.at - .open | .open = null else . end)
      | .total + (if .open == null then 0 else $now - .open end);
    .now as $now
    | ([.tickets[], .history[]] | map(select((.ended // .started // 0) >= $since and .started != null))) as $runs
    | ($runs | map(. as $t | . + {waited: (asked($t) | waited(if ($t.stage | IN("needs-you", "failed")) then $now else $t.closed // $t.ended // $now end))})) as $runs
    | def total($stage): $runs | map(select(.stage == $stage)) | length;
      "since \($since | strflocaltime("%Y-%m-%d %H:%M")): \($runs | length) tickets · \(total("done")) done · \(total("ready")) ready · \($runs | map(select(.stage | IN("needs-you", "failed"))) | length) need you · \($runs | map(.rounds // 0) | add // 0) rounds · waited for answers \($runs | map(.waited) | add // 0 | minutes)",
      (if $checks == null then empty else "full local checks on this Mac: \($checks.run) commits, \($checks.failed) failed" end),
      ($runs[] | "  \(.key)  \(.stage) · \(.rounds // 0) rounds\(if .waited > 0 then " · waited \(.waited | minutes)" else "" end)\(if .handoff.pr then " · \(.handoff.pr)" else "" end)"),
      ([.tickets[] | select(.stage | IN("needs-you", "failed")) | . as $t | .blockers[]? | "  \($t.key): \(.blocker)"] | if . == [] then "no open questions from runs" else "open questions:", .[] end)' "$H/state.json"
  print_questions
}
