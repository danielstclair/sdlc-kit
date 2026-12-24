# shellcheck shell=bash
# What an ask's exception for factory runs covers, sourced by run.sh and asked by `asks.sh check … --factory KEY`.
# The run is looked up each time, so naming a key grants nothing by itself.

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

armed_here() {
  [ -f "$G/$1.switch" ] && [ -f "$G/factory-$1.run" ] \
    && [ "$(sed -n 2p "$G/factory-$1.run")" = "${CLAUDE_CODE_SESSION_ID:-}" ]
}

# Prints why not. Only runs of the switched-on factory count: they are the ones guard.sh holds to these limits.
covers() {
  local key=${1:-} action=${2:-} target=${3:-} repo
  in_queue "$key" || { echo "$key is not a factory run"; return 1; }
  repo=$(origin_repo "$(dir_of "$key")")
  [ -n "$repo" ] && [ "$(lower "${target%%[@#]*}")" = "$(lower "$repo")" ] || { echo "$target is not in the repo of $key"; return 1; }
  [ "$action" = push ] || { echo "it covers pushing the run's own branch, not $action"; return 1; }
  [ "${target#*@}" = "$key" ] || { echo "$target is not the run's own branch"; return 1; }
  armed_here "$key" || { rechecking && can_recheck "$key"; } || { echo "$key is not running in this session with the factory switched on"; return 1; }
}
