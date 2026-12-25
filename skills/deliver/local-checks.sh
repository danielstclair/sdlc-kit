#!/usr/bin/env bash
# A repo's own checks, run on this machine and recorded for the exact commit they ran on.
#   local-checks.sh run <dir> <base>                     → runs test, lint and typecheck (implement/detect-commands.sh) on
#       <dir>'s HEAD, prints a line for each, and records the result; exit 1 when one fails or there is no test command,
#       exit 2 when <dir> has uncommitted files, since the result would not be the commit's; exit 75 when another full test
#       run kept the machine busy (full-run.sh), with nothing run
#   local-checks.sh status <sha> <base sha> → "pass", or why not (exit 1): never run, failed, or run
#       without the base branch's latest commit
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/full-run.sh"
store="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/checks"
usage() { echo "usage: local-checks.sh run <dir> <base> | status <sha> <base sha>" >&2; exit 2; }

uncommitted() { git -C "$1" status --porcelain -- ':(top,exclude).sdlc' ':(top,exclude).prove-it' ':(top,exclude)node_modules.relink'; }

run() {
  local dir=$1 base=$2 head included record commands name command code results='[]' stray
  dir=$(git -C "$dir" rev-parse --show-toplevel) || exit 2
  take_full_run "$dir" || exit 75
  stray=$(uncommitted "$dir")
  [ -z "$stray" ] || { printf 'uncommitted files in %s:\n%s\n' "$dir" "$stray" >&2; exit 2; }
  head=$(git -C "$dir" rev-parse HEAD)
  included=$(git -C "$dir" merge-base HEAD "origin/$base") || exit 2
  record="$store/$head"
  mkdir -p "$store"
  : > "$record.log"
  commands=$(bash "$here/../implement/detect-commands.sh" "$dir") || exit 2
  for name in test lint typecheck; do
    command=$(jq -r --arg n "$name" '.[$n].cmd // empty' <<<"$commands")
    [ -n "$command" ] || { echo "$name: no command"; continue; }
    printf '== %s: %s\n' "$name" "$command" >> "$record.log"
    (cd "$dir" && bash -c "$command") >> "$record.log" 2>&1 </dev/null 9>&-
    code=$?
    echo "$name: $([ $code = 0 ] && echo pass || echo "FAIL ($code)") · $command"
    results=$(jq -c --arg n "$name" --arg c "$command" --argjson e $code '. + [{name: $n, command: $c, exit: $e}]' <<<"$results")
  done
  stray=$(uncommitted "$dir")
  if [ -n "$stray" ] || [ "$(git -C "$dir" rev-parse HEAD)" != "$head" ]; then
    printf 'the checks changed the checkout (commit or ignore these files):\n%s\n' "$stray" | tee -a "$record.log"
    results=$(jq -c '. + [{name: "clean checkout", command: "git status", exit: 1}]' <<<"$results")
  fi
  jq -n --arg base "$included" --argjson results "$results" '{base: $base, at: now, results: $results}' > "$record.json"
  echo "log: $record.log"
  status "$head" "$included"
}

status() {
  local record verdict
  record="$store/$1.json"
  [ -f "$record" ] || { echo "not run on ${1:0:7}"; return 1; }
  verdict=$(jq -r --arg base "$2" '[.results[] | select(.exit != 0).name] as $failed
    | if all(.results[]; .name != "test") then "no test command: pin commands.test in .sdlc/config.json"
      elif $failed != [] then "failed: \($failed | join(", "))"
      elif .base != $base then "run before the latest commit on the base branch"
      else "pass" end' "$record")
  echo "$verdict"
  [ "$verdict" = pass ]
}

case "${1:-}" in
  run) [ $# = 3 ] || usage; run "$2" "$3" ;;
  status) [ $# = 3 ] || usage; status "$2" "$3" ;;
  *) usage ;;
esac
