#!/usr/bin/env bash
set -uo pipefail
. "$(dirname "$0")/../sdlc/lib.sh"

usage() { echo "usage: away.sh on <slug> <repo-dir> [--allow-branch-push] | off <slug>" >&2; exit 1; }

case "${1:-}" in
  on)
    [ $# -eq 3 ] || { [ $# -eq 4 ] && [ "$4" = --allow-branch-push ]; } || usage
    arm_marker "team-$2.away" "$3" || exit 1
    allow="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}/team-$2.allow-push"
    if [ $# -eq 4 ]; then echo "team/$2" > "$allow"; else rm -f "$allow"; fi
    ;;
  off)
    [ $# -eq 2 ] || usage
    disarm_marker "team-$2.away"
    ;;
  *) usage ;;
esac
