#!/usr/bin/env bash
#   patch-id.sh <dir> <base>                → the patch-id of the branch's change (merge-base diff against origin/<base>)
#   patch-id.sh <dir> <base> record <KEY>   → also stores it as the id the self-review verdict covers
#   patch-id.sh <dir> <base> refresh <KEY>  → record, but only when a verdict is already recorded (after the kit's own fix commits)
#   patch-id.sh <dir> <base> check <KEY>    → same | changed | none (no verdict recorded)
#   patch-id.sh clear <KEY>                 → forget the recorded ids, <KEY>-proof included (the run is finished)
#   The id survives merging the base branch in; it changes when the branch's own diff changes.
set -uo pipefail
usage() { echo "usage: patch-id.sh <dir> <base> [record|refresh|check <KEY>] | clear <KEY>" >&2; exit 2; }
home="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/patch-id"
if [ "${1:-}" = clear ]; then
  [ $# = 2 ] || usage
  rm -f "$home/$2" "$home/$2-proof"
  exit 0
fi
[ $# = 2 ] || [ $# = 4 ] || usage
id=$(git -C "$1" diff "origin/$2...HEAD" | git patch-id --stable | cut -d' ' -f1) || exit 1
f="$home/${4:-}"
case "${3:-}" in
  "") echo "$id" ;;
  record) mkdir -p "$home" && echo "$id" > "$f" && echo "$id" ;;
  refresh) [ -f "$f" ] && echo "$id" > "$f"; echo "$id" ;;
  check)
    if [ ! -f "$f" ]; then echo none
    elif [ "$(cat "$f")" = "$id" ]; then echo same
    else echo changed; fi
    ;;
  *) usage ;;
esac
