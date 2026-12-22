#!/usr/bin/env bash
#   reviewed.sh mark <owner/repo> <N> <level> <head-sha> <base-sha> [<high>|-] → records that PR N was reviewed at <level>
#       over <base-sha>..<head-sha> (base = the merge base with the PR's base branch), with <high> high-severity findings
#       left open (default 0; `-` reads them from stdin as [{"file","line","issue"}] and stores them, so the next
#       review can recheck them), in $SDLC_KIT_HOME/reviewed/<owner>_<repo>_<N>. When <head-sha> is the PR's current head it
#       also stores the patch-id of the PR's diff (whitespace counts), so a rebase that keeps the change keeps the review.
#       A rebase is trusted when the PR's own hunks and their context come through unchanged.
#   reviewed.sh check <owner/repo> <N> <head-sha> [<base-sha>] [<patch-id>] → `<level> <date> <head> high:<n>` (exit 0) when
#       the marker covers that head (and merge base), or a different head with the same patch-id; else none | stale: … (exit 1)
#   reviewed.sh patch <owner/repo> <N> → the patch-id of the PR's current diff
#   reviewed.sh since <owner/repo> <N> <head-sha> <base-sha> <level> <checkout> → what a re-review at <level> must cover:
#       {"from","tree","highs"} (exit 0), where <tree> is the reviewed head with the base branch up to <base-sha> merged in,
#       so `git diff <tree> <head-sha>` holds every change since the review and none of the base's; or `full: <why>` (exit 1)
#   The merge gate (sdlc/merge-gate.sh) reads it before a merge into the default or a protected branch.
set -uo pipefail
usage() { echo "usage: reviewed.sh mark <owner/repo> <N> <quick|standard|deep> <head-sha> <base-sha> [<high>|-] | check <owner/repo> <N> <head-sha> [<base-sha>] [<patch-id>] | patch <owner/repo> <N> | since <owner/repo> <N> <head-sha> <base-sha> <quick|standard|deep> <checkout>" >&2; exit 2; }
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
    { [ $# = 6 ] || [ $# = 7 ]; } && [[ $4 =~ ^(quick|standard|deep)$ ]] && [[ ${7:-0} =~ ^([0-9]+|-)$ ]] || usage
    high=${7:-0} highs=null
    if [ "$high" = - ]; then
      highs=$(jq -cse 'if length == 1 and (.[0] | type == "array" and all(.[]; (.issue | type) == "string"))
        then .[0] | map({file, line, issue}) else error("expected one JSON array of {file, line, issue}") end') || exit 2
      high=$(jq length <<<"$highs")
    fi
    head_now() { gh pr view "$3" --repo "$2" --json headRefOid --jq .headRefOid 2>/dev/null; }
    patch=""
    [ "$(head_now "$@")" = "$5" ] && patch="$(pr_patch "$2" "$3")"
    [ "$(head_now "$@")" = "$5" ] || patch=""
    mkdir -p "$dir"
    jq -cn --arg h "$5" --arg b "$6" --arg l "$4" --arg p "$patch" --argjson high "$high" --argjson highs "$highs" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{head:$h, base:$b, level:$l, patch:(if $p == "" then null else $p end), high:$high, highs:$highs, at:$at}' > "$f"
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
  since)
    [ $# = 7 ] && [[ $6 =~ ^(quick|standard|deep)$ ]] || usage
    head=$4 base=$5 level=$6 checkout=$7
    full() { echo "full: $1"; exit 1; }
    ancestor() { git -C "$checkout" merge-base --is-ancestor "$1" "$2" 2>/dev/null; }
    rank() { case "$1" in quick) echo 1 ;; standard) echo 2 ;; deep) echo 3 ;; *) echo 0 ;; esac; }
    [ -f "$f" ] || full "no earlier review recorded"
    IFS=$'\t' read -r from from_base from_level high listed < <(jq -r '[.head, .base, .level, (.high // 0), (.highs // [] | length)] | @tsv' "$f")
    [ -n "${listed:-}" ] || full "the review marker is unreadable"
    [ "$from" != "$head" ] || full "no commits since the review of ${head:0:7}"
    [ "$(rank "$from_level")" -ge "$(rank "$level")" ] || full "the earlier review was only $from_level"
    [ "$high" = "$listed" ] || full "the earlier review left $high high finding(s) open without listing them"
    ancestor "$from" "$head" || full "the reviewed head ${from:0:7} is not an ancestor of ${head:0:7} (rebase or force-push)"
    ancestor "$base" "$head" && ancestor "$from_base" "$base" || full "the merge base moved off ${from_base:0:7}, so the PR holds commits the earlier review did not cover"
    merged=$(git -C "$checkout" merge-tree --write-tree "$from" "$base" 2>/dev/null)
    [ $? -le 1 ] && tree=$(head -1 <<<"$merged") && [[ $tree =~ ^[0-9a-f]{40,64}$ ]] || full "git merge-tree failed (needs git 2.38 or newer)"
    jq -c --arg tree "$tree" '{from: .head, tree: $tree, highs: (.highs // [])}' "$f"
    ;;
  *) usage ;;
esac
