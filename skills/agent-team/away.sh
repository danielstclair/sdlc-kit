#!/usr/bin/env bash
set -uo pipefail

G="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"
usage() { echo "usage: away.sh on <slug> <repo-dir> | off <slug>" >&2; exit 1; }

case "${1:-}" in
  on)
    [ $# -eq 3 ] || usage
    common="$(git -C "$3" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || { echo "away.sh: $3 is not a git repo" >&2; exit 1; }
    mkdir -p "$G"
    echo "$common" > "$G/team-$2.away"
    echo "$G/team-$2.away"
    ;;
  off)
    [ $# -eq 2 ] || usage
    [ -f "$G/team-$2.denied" ] && cat "$G/team-$2.denied"
    rm -f "$G/team-$2.away" "$G/team-$2.denied"
    ;;
  *) usage ;;
esac
