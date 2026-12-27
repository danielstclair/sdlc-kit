#!/usr/bin/env bash
#   patch-id.sh <dir> <base>                → the patch-id of the branch's change (merge-base diff against origin/<base>)
#   patch-id.sh <dir> <base> record <KEY> [proof]   → also stores it as the id the self-review verdict (or, with proof, the prove-it verdict) covers
#   patch-id.sh <dir> <base> refresh <KEY> [proof]  → record, but only when a verdict is already recorded (after the kit's own fix commits);
#                                                     refused (exit 3) while a `changed` from check is unresolved
#   patch-id.sh <dir> <base> check <KEY> [proof]    → same | changed | none (no verdict recorded); `changed` leaves <KEY>[.proof].stale,
#                                                     which only record (after re-running the review or proof) clears
#   patch-id.sh <dir> <base> record|check <KEY> reviewed → the id a clean three-axis self-review covers, which deliver reuses;
#                                                     refresh never moves it, so a fix commit always reads `changed`
#   patch-id.sh clear <KEY>                         → forget every recorded id (the run is finished)
#   The id survives merging the base branch in; it changes when the branch's own diff changes.
set -uo pipefail
usage() { echo "usage: patch-id.sh <dir> <base> [record|refresh|check <KEY> [proof|reviewed]] | clear <KEY>" >&2; exit 2; }
proof_file() { echo "$home/$1.proof"; }
home="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/patch-id"
if [ "${1:-}" = clear ]; then
  [ $# = 2 ] || usage
  rm -f "$home/$2" "$home/$2.stale" "$(proof_file "$2")" "$(proof_file "$2").stale" "$home/$2.reviewed" "$home/$2.reviewed.stale"
  exit 0
fi
[ $# = 2 ] || [ $# = 4 ] || { [ $# = 5 ] && { [ "$5" = proof ] || [ "$5" = reviewed ]; }; } || usage
[ "${3:-}:${5:-}" = refresh:reviewed ] && usage
id=$(git -C "$1" diff "origin/$2...HEAD" | git -C "$1" patch-id --verbatim | cut -d' ' -f1) || exit 1
[ -n "$id" ] || { echo "patch-id.sh: no change against origin/$2 in $1" >&2; exit 1; }
f="$home/${4:-}"
[ "${5:-}" = proof ] && f="$(proof_file "$4")"
[ "${5:-}" = reviewed ] && f="$home/$4.reviewed"
case "${3:-}" in
  "") echo "$id" ;;
  record) mkdir -p "$home" && echo "$id" > "$f" && rm -f "$f.stale" && echo "$id" ;;
  refresh)
    if [ -f "$f.stale" ]; then
      echo "patch-id.sh: check said changed for $4${5:+ $5}: re-run the ${5:-self-review} step, then record (refresh is only for the kit's own fix commits)" >&2
      exit 3
    fi
    [ -f "$f" ] && echo "$id" > "$f"; echo "$id" ;;
  check)
    if [ ! -f "$f" ]; then echo none
    elif [ "$(cat "$f")" = "$id" ]; then echo same
    else touch "$f.stale"; echo changed; fi
    ;;
  *) usage ;;
esac
