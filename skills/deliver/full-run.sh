#!/usr/bin/env bash
# One full test run at a time on this machine, and ports of its own for each checkout.
#   full-run.sh run <dir> "<command>" → waits for its turn, runs the command in <dir> and exits as it does; exit 75 when the
#       turn did not come within $SDLC_FULL_RUN_WAIT seconds (default 3600), with nothing run
#   full-run.sh port <dir>            → the first of 20 ports that no other checkout is given
# The command finds that port in $SDLC_TEST_PORT. Sourced, it gives `take_full_run <dir>`, which keeps the turn until the
# calling shell ends. The turn is a kernel lock on $SDLC_KIT_HOME/full-run.lock: it goes when its holder dies, however it
# dies, and never before. A run started inside a run that has the turn goes ahead.
full_run_home="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}"
full_run_lock="$full_run_home/full-run.lock"

lock_fd_9() {
  perl -MFcntl=:flock -e 'open(my $lock, ">&=", 9) or exit 1; my $end = time + shift; until (flock($lock, LOCK_EX | LOCK_NB)) { exit 1 if time >= $end; sleep 1 }' "$1"
}

test_port() (
  ports="$full_run_home/ports"
  dir=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null || (cd "$1" && pwd -P)) && mkdir -p "$full_run_home" && exec 9>>"$ports.lock" && lock_fd_9 10 || exit 1
  touch "$ports"
  while IFS=$'\t' read -r port owner; do
    [ "$owner" != "$dir" ] || { echo "$port"; exit; }
  done < "$ports"
  while IFS=$'\t' read -r port owner; do
    [ ! -d "$owner" ] || printf '%s\t%s\n' "$port" "$owner"
  done < "$ports" > "$ports.new"
  port=20000
  while cut -f1 "$ports.new" | grep -qx "$port"; do port=$((port + 20)); done
  printf '%s\t%s\n' "$port" "$dir" >> "$ports.new"
  mv "$ports.new" "$ports"
  echo "$port"
)

take_full_run() {
  local wait=${SDLC_FULL_RUN_WAIT:-3600}
  SDLC_TEST_PORT=$(test_port "$1") || { echo "no test port for $1"; return 75; }
  export SDLC_TEST_PORT
  [ "${SDLC_FULL_RUN:-}" != "$full_run_lock" ] || return 0
  exec 9>>"$full_run_lock" || return 75
  if ! lock_fd_9 0; then
    echo "waiting up to $((wait / 60)) min for another full test run: $(cat "$full_run_lock")" >&2
    lock_fd_9 "$wait" || { echo "nothing was run: another full test run is still going after $((wait / 60)) min: $(cat "$full_run_lock")"; exec 9>&-; return 75; }
  fi
  echo "$1 (pid $$, since $(date +%H:%M))" > "$full_run_lock"
  export SDLC_FULL_RUN="$full_run_lock"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -uo pipefail
  case "${1:-} $#" in
    "run 3") take_full_run "$2" || exit; (cd "$2" && bash -c "$3") 9>&- ;;
    "port 2") test_port "$2" ;;
    *) echo 'usage: full-run.sh run <dir> "<command>" | port <dir>' >&2; exit 2 ;;
  esac
fi
