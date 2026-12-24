#!/usr/bin/env bash
#   guards.sh [status] | on <guard…|all> | off <guard…|all> | relaxed | strict | reset
#   relaxed (default) and strict: what away factory runs may do under the rebase, files and rules guards. Choosing one
#   clears those three switches; a guard switched on by name afterwards stays strict.
#   Switches live in $SDLC_KIT_HOME/guards/<guard>, one set per machine, and apply from the next tool call.
set -uo pipefail
. "$(dirname "$0")/../sdlc/lib.sh"

GUARDS="asks review merge pr push rebase files rules"

usage() { echo "usage: guards.sh [status] | on <guard…|all> | off <guard…|all> | relaxed | strict | reset   (guards: $GUARDS)" >&2; exit 2; }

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
  case "$(guard_profile)" in
    relaxed) echo "profile relaxed: away factory runs go on past repo ask rules, may edit CI workflows and rebase their own branch, unless that guard was switched on by name" ;;
    *) echo "profile strict: away factory runs are held to every guard above" ;;
  esac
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

clear_switches() {
  local name
  for name in "$@"; do rm -f "$(guard_switches)/${name:?}"; done
}

choose_profile() {
  mkdir -p "$(guard_switches)" || exit 1
  clear_switches rebase files rules
  echo "$1" > "$(guard_switches)/profile"
}

cmd=${1:-status}
[ $# -eq 0 ] || shift
case "$cmd" in
  status) ;;
  on|off) switch "$cmd" "$@" ;;
  relaxed|strict) choose_profile "$cmd" ;;
  reset)
    # shellcheck disable=SC2086
    clear_switches $GUARDS profile ;;
  *) usage ;;
esac
status
