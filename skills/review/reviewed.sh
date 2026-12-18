#!/usr/bin/env bash
#   reviewed.sh mark <owner/repo> <N> <level> <head-sha> <base-sha> [<high>] → records that PR N was reviewed at <level>
#       over <base-sha>..<head-sha> (base = the merge base with the PR's base branch), with <high> high-severity findings
#       left open (default 0), in $SDLC_KIT_HOME/reviewed/<owner>_<repo>_<N>. When <head-sha> is the PR's current head it
#       also stores the patch-id of the PR's diff (whitespace counts), so a rebase that keeps the change keeps the review.
#       A rebase is trusted when the PR's own hunks and their context come through unchanged.
#   reviewed.sh check <owner/repo> <N> <head-sha> [<base-sha>] [<patch-id>] → `<level> <date> <head> high:<n>` (exit 0) when
#       the marker covers that head (and merge base), or a different head with the same patch-id; else none | stale: … (exit 1)
#   reviewed.sh patch <owner/repo> <N> → the patch-id of the PR's current diff
#   The merge gate (sdlc/merge-gate.sh) reads it before a merge into the default or a protected branch.
set -uo pipefail
usage() { echo "usage: reviewed.sh mark <owner/repo> <N> <quick|standard|deep> <head-sha> <base-sha> [<high>] | check <owner/repo> <N> <head-sha> [<base-sha>] [<patch-id>] | patch <owner/repo> <N>" >&2; exit 2; }
dir="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/reviewed"
[ $# -ge 3 ] || usage
f="$dir/${2//\//_}_$3"
pr_patch() { gh pr diff "$2" --repo "$1" 2>/dev/null | git patch-id --verbatim | cut -d' ' -f1; }
case "$1" in
  patch)
    [ $# = 3 ] || usage
    pr_patch "$2" "$3"
    ;;
  mark)
    { [ $# = 6 ] || [ $# = 7 ]; } && [[ $4 =~ ^(quick|standard|deep)$ ]] && [[ ${7:-0} =~ ^[0-9]+$ ]] || usage
    head_now() { gh pr view "$3" --repo "$2" --json headRefOid --jq .headRefOid 2>/dev/null; }
    patch=""
    [ "$(head_now "$@")" = "$5" ] && patch="$(pr_patch "$2" "$3")"
    [ "$(head_now "$@")" = "$5" ] || patch=""
    mkdir -p "$dir"
    jq -cn --arg h "$5" --arg b "$6" --arg l "$4" --arg p "$patch" --argjson high "${7:-0}" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{head:$h, base:$b, level:$l, patch:(if $p == "" then null else $p end), high:$high, at:$at}' > "$f"
    cat "$f"
    ;;
  check)
    [ $# -ge 4 ] && [ $# -le 6 ] || usage
    [ -f "$f" ] || { echo none; exit 1; }
    out=$(jq -r --arg h "$4" --arg b "${5:-}" --arg p "${6:-}" '
      def ok: "\(.level) \(.at) \(.head) high:\(.high // 0)";
      if .head == $h and ($b == "" or .base == $b) then ok
      elif $p != "" and .patch == $p then ok
      elif .head != $h then "stale: reviewed \(.head[0:7]) at \(.level), head is now \($h[0:7]) and the change differs"
      else "stale: reviewed from \(.base[0:7]), merge base is now \($b[0:7]) (review the whole range)" end' "$f") || exit 1
    echo "$out"
    [[ $out != stale:* ]]
    ;;
  *) usage ;;
esac
