#!/usr/bin/env bash
# Whose fault the failed tests of a full run are. It never replaces a clean full run.
#   retest.sh failed < <log>           → the failed tests a log names, one per line: Playwright (`<file> › <title>`), Vitest, Jest,
#       pytest, cargo test, cargo-nextest, go test, or any script that prints `FAIL <name>`
#   retest.sh sort <dir> <base> <log>  → runs each failed test alone on <dir>'s HEAD, and one that fails again on origin/<base>
#       too, in the same checkout. Prints a line for each: `alone<TAB><test>` it passes, `both<TAB>…` it fails on the base as
#       well, `branch<TAB>…` it fails on the branch only, or the base has no such test. Exit 3 and the reason when it cannot tell
# `commands.retest` in the sdlc config is the command that runs the one test named in its last argument, building what the
# test needs. Without it only `pytest`, `cargo test` and `go test ./...` as the test command can be sorted.
set -uo pipefail
PLUGIN_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$PLUGIN_ROOT/skills/sdlc/lib.sh"
. "$PLUGIN_ROOT/skills/sdlc/factory/recheck.sh"
MOST=10

cannot() { echo "$1"; exit 3; }

failed() {
  perl -ne '
    s/\e\[[0-9;]*m//g; s/\s+$//;
    my $test;
    if (/^\s*FAIL\s+\[\s*[\d.]+s\]\s+(?:\(\s*\d+\/\d+\)\s+)?(\S.*)$/) { $test = $1 }
    elsif (/^test (\S+)(?: - should panic)? \.\.\. FAILED$/) { $test = $1 }
    elsif (/^--- FAIL: (\S+)/) { $test = $1 }
    elsif (/^FAILED (\S+?::.+?)(?: - .*)?$/) { $test = $1 }
    elsif (/^\s+\d+\) (?:\[[^\]]+\] › )?(\S+?):\d+:\d+ › (.+)$/) { $test = "$1 › $2"; $test =~ s/(?: |─)+$// }
    elsif (/^ *FAIL +(\S.*)$/) { $test = $1; $test =~ s/ \([\d.]+ ?m?s\)$// }
    print "$test\n" if defined $test && !$seen{$test}++'
}

retest_command() {
  local configured test
  configured=$(bash "$PLUGIN_ROOT/skills/sdlc/config.sh" "$1" .commands.retest)
  [ -z "$configured" ] || { echo "$configured"; return; }
  test=$(bash "$PLUGIN_ROOT/skills/implement/detect-commands.sh" "$1" | jq -r '.test.cmd // empty')
  case "$test" in
    pytest|"uv run pytest"|"poetry run pytest") echo "$test" ;;
    "cargo test") echo "cargo test -- --exact" ;;
    "go test ./...") echo "go test ./... -count=1 -run" ;;
    *) return 1 ;;
  esac
}

runs() {
  local out code
  out=$(cd "$dir" && bash -c "$command \"\$@\"" retest "$1" 2>&1 </dev/null)
  code=$?
  printf '== alone on %s: %s\n%s\n' "$(git -C "$dir" rev-parse --short HEAD)" "$1" "$out" >> "$log.retest"
  [ $code != 0 ] || return 0
  case $code in 126|127) return 3 ;; esac
  ! failed <<<"$out" | grep -qxF -- "$1" || return 1
  return 2
}

on_base_too() {
  local file=$1 title=''
  case "$1" in
    *" › "*) file=${1%% › *} title=${1##* › } ;;
    *" > "*) file=${1%% > *} title=${1##* > } ;;
    *::*) file=${1%%::*} title=${1##*::} title=${title%%\[*} ;;
  esac
  file=$(git -C "$dir" -c core.quotePath=false ls-files | WANT="$file" awk '$0 == ENVIRON["WANT"] || substr($0, length($0) - length(ENVIRON["WANT"])) == "/" ENVIRON["WANT"] { print; exit }')
  [ -n "$file" ] && grep -qF -- "$title" "$dir/$file"
}

go_back() {
  [ "$(git -C "$dir" symbolic-ref -q --short HEAD)" != "$branch" ] || return 0
  git -C "$dir" checkout -q "$branch" && settle_deps "$dir" "$branch" "origin/$base" >/dev/null 2>&1
}

sort_failed() {
  local tests
  branch=$(git -C "$dir" symbolic-ref -q --short HEAD) || cannot "$dir is not on a branch"
  command=$(retest_command "$dir") || cannot "this repo names no command that runs one test: set commands.retest in .sdlc/config.json"
  tests=$(failed < "$log")
  [ -n "$tests" ] || cannot "the log names no failed test"
  [ "$(wc -l <<<"$tests")" -le "$MOST" ] || cannot "more than $MOST tests failed"
  take_full_run "$dir" || exit 3
  trap 'exit 3' INT TERM
  (exec 9>&-; run_alone "$tests")
}

run_alone() {
  local again=() test
  : > "$log.retest"
  while IFS= read -r test; do
    runs "$test"
    case $? in
      0) printf 'alone\t%s\n' "$test" ;;
      1) again+=("$test") ;;
      *) cannot "running \"$test\" alone does not work: $log.retest" ;;
    esac
  done <<<"$1"
  [ ${#again[@]} -gt 0 ] || return 0
  trap go_back EXIT
  trap 'exit 3' INT TERM
  git -C "$dir" update-ref "refs/sdlc-deps/$branch" "origin/$base"
  git -C "$dir" checkout -q --detach "origin/$base" 2>/dev/null || cannot "$dir cannot switch to $base"
  refresh_deps "$dir" "$branch" >/dev/null 2>&1 || cannot "the dependencies of $base do not install"
  for test in "${again[@]}"; do
    runs "$test"
    case $? in
      1) printf 'both\t%s\n' "$test" ;;
      3) cannot "running \"$test\" on $base does not work: $log.retest" ;;
      2) ! on_base_too "$test" || cannot "running \"$test\" on $base does not work: $log.retest"; printf 'branch\t%s\n' "$test" ;;
      *) printf 'branch\t%s\n' "$test" ;;
    esac
  done
  go_back || cannot "$dir cannot go back to $branch"
}

case "${1:-} $#" in
  "failed 1") failed ;;
  "sort 4") dir=$(git -C "$2" rev-parse --show-toplevel) || exit 2; base=$3 log=$4 branch='' command=''; sort_failed ;;
  *) echo "usage: retest.sh failed < <log> | sort <dir> <base> <log>" >&2; exit 2 ;;
esac
