#!/usr/bin/env bash
#   Hides which of two screenshots is the new one, and tells you afterwards.
#   blind-pair.sh make <run dir> <pair> <old.png> <new.png>  → <run dir>/pairs/<pair>-A.png and -B.png, in random order
#   blind-pair.sh winner <run dir> <pair> <A|B|tie>          → prints new, old or tie
set -euo pipefail
usage() { sed -n '2,4p' "$0" >&2; exit 2; }
[ $# -ge 4 ] || usage
command=$1 run=$2 pair=$3
key="$run/pair-keys/$pair"

case "$command" in
  make)
    [ $# -eq 5 ] || usage
    old=$4 new=$5
    mkdir -p "$run/pairs" "$run/pair-keys"
    if [ $((RANDOM % 2)) -eq 0 ]; then new_side=A old_side=B; else new_side=B old_side=A; fi
    cp "$old" "$run/pairs/$pair-$old_side.png"
    cp "$new" "$run/pairs/$pair-$new_side.png"
    echo "$new_side" > "$key" ;;
  winner)
    new_side=$(cat "$key")
    case "$4" in
      tie) echo tie ;;
      "$new_side") echo new ;;
      A|B) echo old ;;
      *) usage ;;
    esac ;;
  *) usage ;;
esac
