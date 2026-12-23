#!/usr/bin/env bash
#   guards.sh [status] | on <guard…|all> | off <guard…|all> | reset
#   Switches live in $SDLC_KIT_HOME/guards/<guard>, one set per machine, and apply from the next tool call.
set -uo pipefail
. "$(dirname "$0")/../sdlc/lib.sh"

GUARDS="asks review merge pr push rebase files rules"

usage() { echo "usage: guards.sh [status] | on <guard…|all> | off <guard…|all> | reset   (guards: $GUARDS)" >&2; exit 2; }

covers() {
  case "$1" in
    asks) echo "every session: a merge must meet the conditions in the asks ledger" ;;
    review) echo "every session: a merge into the default or a protected branch needs a review" ;;
    merge) echo "unattended runs: no PR merge" ;;
    pr) echo "agent-team --away: no PR create" ;;
    push) echo "unattended runs: no force push or push to a base branch; agent-team --away: no push" ;;
    rebase) echo "unattended runs: no rebase" ;;
    files) echo "unattended runs: no edits to .env* or CI workflows" ;;
    rules) echo "unattended runs: the repo's own Bash deny/ask rules" ;;
  esac
}

status() {
  local guard
  for guard in $GUARDS; do
    printf '%-7s %-4s %s\n' "$guard" "$(guard_on "$guard" && echo on || echo off)" "$(covers "$guard")"
  done
}

switch() {
  local value=$1 guard
  shift
  [ $# -gt 0 ] || usage
  # shellcheck disable=SC2086
  [ "$*" = all ] && set -- $GUARDS
  for guard in "$@"; do
    case " $GUARDS " in *" $guard "*) ;; *) usage ;; esac
  done
  mkdir -p "$(guard_switches)" || exit 1
  for guard in "$@"; do echo "$value" > "$(guard_switches)/$guard" || exit 1; done
}

cmd=${1:-status}
[ $# -eq 0 ] || shift
case "$cmd" in
  status) ;;
  on|off) switch "$cmd" "$@" ;;
  reset) for guard in $GUARDS; do rm -f "$(guard_switches)/$guard"; done ;;
  *) usage ;;
esac
status
