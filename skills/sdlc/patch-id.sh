#!/usr/bin/env bash
#   patch-id.sh <dir> <base>                → the patch-id of the branch's change (merge-base diff against origin/<base>)
#   patch-id.sh <dir> <base> record <KEY> [proof]   → also stores it as the id the self-review verdict (or, with proof, the prove-it verdict) covers
#   patch-id.sh <dir> <base> refresh <KEY> [proof]  → record, but only when a verdict is already recorded (after the kit's own fix commits)
#   patch-id.sh <dir> <base> check <KEY> [proof]    → same | changed | none (no verdict recorded)
#   patch-id.sh clear <KEY>                         → forget both recorded ids (the run is finished)
#   The id survives merging the base branch in; it changes when the branch's own diff changes.
set -uo pipefail
usage() { echo "usage: patch-id.sh <dir> <base> [record|refresh|check <KEY> [proof]] | clear <KEY>" >&2; exit 2; }
proof_file() { echo "$home/$1.proof"; }
home="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/patch-id"
if [ "${1:-}" = clear ]; then
  [ $# = 2 ] || usage
  rm -f "$home/$2" "$(proof_file "$2")"
  exit 0
fi
[ $# = 2 ] || [ $# = 4 ] || { [ $# = 5 ] && [ "$5" = proof ]; } || usage
id=$(git -C "$1" diff "origin/$2...HEAD" | git -C "$1" patch-id --stable | cut -d' ' -f1) || exit 1
[ -n "$id" ] || { echo "patch-id.sh: no change against origin/$2 in $1" >&2; exit 1; }
f="$home/${4:-}"
[ "${5:-}" = proof ] && f="$(proof_file "$4")"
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
