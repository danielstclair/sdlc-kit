#!/usr/bin/env bash
set -uo pipefail
. "$(dirname "$0")/../sdlc/lib.sh"

usage() { echo "usage: away.sh on <slug> <repo-dir> | off <slug>" >&2; exit 1; }

case "${1:-}" in
  on)
    [ $# -eq 3 ] || usage
    arm_marker "team-$2.away" "$3" || exit 1
    ;;
  off)
    [ $# -eq 2 ] || usage
    disarm_marker "team-$2.away"
    ;;
  *) usage ;;
esac
