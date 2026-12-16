#!/usr/bin/env bash
#   reviewed.sh mark <owner/repo> <N> <level> <head-sha> <base-sha> → records that PR N was reviewed at <level> over
#       <base-sha>..<head-sha> (base = the merge base with the PR's base branch) in $SDLC_KIT_HOME/reviewed/<owner>_<repo>_<N>
#   reviewed.sh check <owner/repo> <N> <head-sha> [<base-sha>] → `<level> <date> <head>` (exit 0) when the marker covers
#       exactly that head (and that merge base); else none | stale: … (exit 1)
#   The merge gate (sdlc/merge-gate.sh) reads it before a merge into the default or a protected branch.
set -uo pipefail
usage() { echo "usage: reviewed.sh mark <owner/repo> <N> <quick|standard|deep> <head-sha> <base-sha> | check <owner/repo> <N> <head-sha> [<base-sha>]" >&2; exit 2; }
dir="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/reviewed"
[ $# -ge 4 ] || usage
f="$dir/${2//\//_}_$3"
case "$1" in
  mark)
    [ $# = 6 ] && [[ $4 =~ ^(quick|standard|deep)$ ]] || usage
    mkdir -p "$dir"
    jq -cn --arg h "$5" --arg b "$6" --arg l "$4" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{head:$h, base:$b, level:$l, at:$at}' > "$f"
    cat "$f"
    ;;
  check)
    [ $# = 4 ] || [ $# = 5 ] || usage
    [ -f "$f" ] || { echo none; exit 1; }
    out=$(jq -r --arg h "$4" --arg b "${5:-}" '
      if .head != $h then "stale: reviewed \(.head[0:7]) at \(.level), head is now \($h[0:7])"
      elif $b != "" and .base != $b then "stale: reviewed from \(.base[0:7]), merge base is now \($b[0:7]) (review the whole range)"
      else "\(.level) \(.at) \(.head)" end' "$f") || exit 1
    echo "$out"
    [[ $out != stale:* ]]
    ;;
  *) usage ;;
esac
