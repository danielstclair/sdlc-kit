#!/usr/bin/env bash
#   reviewed.sh mark <owner/repo> <N> <level> <head-sha> <base-sha> [<high>|-] → records that PR N was reviewed at <level>
#       over <base-sha>..<head-sha> (base = the merge base with the PR's base branch), with <high> high-severity findings
#       left open (default 0; `-` reads them from stdin as [{"file","line","issue"}] and stores them, so the next
#       review can recheck them), in $SDLC_KIT_HOME/reviewed/<owner>_<repo>_<N>. When <head-sha> is the PR's current head it
#       also stores the patch-id of the PR's diff (whitespace counts), so a rebase that keeps the change keeps the review.
#       A rebase is trusted when the PR's own hunks and their context come through unchanged. It also stores the changed
#       lines alone and where they sit, for a new head whose surroundings the base branch changed.
#   reviewed.sh check <owner/repo> <N> <head-sha> [<base-sha>] [<patch-id>] → `<level> <date> <head> high:<n>` (exit 0) when
#       the marker covers that head (and merge base), or a different head with the same patch-id, or, given <base-sha>, one
#       whose added and removed lines, files, modes, renames and binary content are the reviewed ones, at the lines where the
#       base branch's own changes put them; else none | stale: … (exit 1). Lines that moved in the file are stale, and so are
#       lines the base branch inserted at the same spot or changed.
#   reviewed.sh skip <owner/repo> <N> <head-sha> → records, in <marker file>.skip, that the user chose to merge exactly this
#       head without a review. `check` then prints `skipped <date> <head> not reviewed, user's choice, high:0` (exit 0) unless a
#       clean review covers the head; the closing high:0 is what the merge gate parses, not a finding. The marker and `since`
#       are untouched, and a later `mark` drops the skip.
#   reviewed.sh patch <owner/repo> <N> → the patch-id of the PR's current diff
#   reviewed.sh since <owner/repo> <N> <head-sha> <base-sha> <level> <checkout> → what a re-review at <level> must cover:
#       {"from","tree","highs"} (exit 0), where <tree> is the reviewed head with the base branch up to <base-sha> merged in,
#       so `git diff <tree> <head-sha>` holds every change since the review and none of the base's; or `full: <why>` (exit 1)
#   The merge gate (sdlc/merge-gate.sh) reads it before a merge into the default or a protected branch.
set -uo pipefail
usage() { echo "usage: reviewed.sh mark <owner/repo> <N> <quick|standard|deep> <head-sha> <base-sha> [<high>|-] | check <owner/repo> <N> <head-sha> [<base-sha>] [<patch-id>] | skip <owner/repo> <N> <head-sha> | patch <owner/repo> <N> | since <owner/repo> <N> <head-sha> <base-sha> <quick|standard|deep> <checkout>" >&2; exit 2; }
dir="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/reviewed"
[ $# -ge 3 ] || usage
f="$dir/${2//\//_}_$3"
pr_patch() { gh pr diff "$2" --repo "$1" 2>/dev/null | git patch-id --verbatim | cut -d' ' -f1; }
range_diff() {
  local range="repos/$1/compare/$2...$3" out
  [ "$(gh api "$range" --jq '"\(.merge_base_commit.sha) \(.files | length < 300)"' 2>/dev/null)" = "$2 true" ] || return 1
  out=$(gh api "$range" -H "Accept: application/vnd.github.diff" 2>/dev/null) || return 1
  [ -z "$out" ] || [[ $out == "diff --git "* ]] || return 1
  printf '%s\n' "$out"
}
changes() {
  LC_ALL=C awk -v want="$1" '
    function show() { if (want == "lines") print }
    function run_ends() { if (at && want == "places" && file != "/dev/null") print file "\t" at "\t" gone "\t" added; at = 0 }
    /^\\/ { if (touched) show(); next }
    old > 0 || new > 0 {
      touched = /^[-+]/
      if (!touched) { run_ends(); old--; new--; line++; next }
      if (!at) { at = line; gone = added = 0; if (want == "lines") print "@" }
      if (/^-/) { old--; line++; gone++ } else { new--; added++ }
      show(); next
    }
    { run_ends(); touched = 0 }
    /^@@ / {
      split($2, from, ","); split($3, to, ",")
      old = from[2] == "" ? 1 : from[2]; new = to[2] == "" ? 1 : to[2]
      line = -from[1] + (old == 0); next
    }
    /^(dis)?similarity index / { next }
    /^index / { blobs = $0; next }
    /^(GIT binary patch|Binary files )/ && want == "lines" { print blobs }
    /^--- / { file = substr($0, 5); sub(/\t$/, "", file) }
    { show() }
    END { run_ends() }'
}
moved_by_base() {
  LC_ALL=C awk -F'\t' '
    base { n = ++runs[$1]; start[$1, n] = $2; end[$1, n] = $2 + $3; grew[$1, n] = $4 - $3; next }
    {
      at = $2
      for (i = 1; i <= runs[$1]; i++) {
        s = start[$1, i]; e = end[$1, i]
        if (s == e && s == $2 && $3 == 0) at = "clash"
        else if (e <= $2) { if (at != "clash") at += grew[$1, i] }
        else if (s < $2 + $3) at = "clash"
        if (at == "clash") break
      }
      print $1 "\t" at "\t" $3 "\t" $4
    }' base=1 <(changes places <<<"$2") base=0 <(printf '%s' "$1")
}
same_lines() {
  local repo=$1 head=$2 base=$3 from places now upstream=''
  from=$(jq -r '.base' "$f") places=$(jq -r '.places // empty' "$f")
  [ -n "$base" ] && jq -e '.lines' "$f" >/dev/null && now=$(range_diff "$repo" "$base" "$head") && [ -n "$now" ] || return 1
  [ "$(changes lines <<<"$now" | git hash-object --stdin)" = "$(jq -r .lines "$f")" ] || return 1
  [ "$from" = "$base" ] || upstream=$(range_diff "$repo" "$from" "$base") || return 1
  [ "$(moved_by_base "$places" "$upstream")" = "$(changes places <<<"$now")" ]
}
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
    lines="" places=""
    if whole=$(range_diff "$2" "$6" "$5") && [ -n "$whole" ]; then
      lines=$(changes lines <<<"$whole" | git hash-object --stdin)
      places=$(changes places <<<"$whole")
    fi
    mkdir -p "$dir"
    jq -cn --arg h "$5" --arg b "$6" --arg l "$4" --arg lines "$lines" --rawfile places <(printf '%s' "$places") --arg p "$patch" --argjson high "$high" --argjson highs "$highs" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{head:$h, base:$b, level:$l, patch:(if $p == "" then null else $p end), high:$high, highs:$highs, at:$at}
        + (if $lines == "" then {} else {lines: $lines, places: $places} end)' > "$f"
    rm -f "$f.skip"
    jq -c 'del(.places)' "$f"
    ;;
  skip)
    [ $# = 4 ] && [ -n "$4" ] || usage
    mkdir -p "$dir"
    jq -cn --arg h "$4" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{skipped:$h, at:$at}' > "$f.skip"
    cat "$f.skip"
    ;;
  check)
    [ $# -ge 4 ] && [ $# -le 6 ] || usage
    skipped=""
    [ -f "$f.skip" ] && skipped=$(jq -r --arg h "$4" 'select(.skipped == $h) | "skipped \(.at) \(.skipped) not reviewed, user'"'"'s choice, high:0"' "$f.skip")
    [ -f "$f" ] || { echo "${skipped:-none}"; [ -n "$skipped" ]; exit; }
    out=$(jq -r --arg h "$4" --arg b "${5:-}" --arg p "${6:-}" '
      def ok: "\(.level) \(.at) \(.head) high:\(.high // 0)";
      if .head == $h and ($b == "" or .base == $b) then ok
      elif $p != "" and .patch == $p then ok
      elif .head != $h then "stale: reviewed \(.head[0:7]) at \(.level), head is now \($h[0:7]) and the change differs"
      else "stale: reviewed from \(.base[0:7]), merge base is now \($b[0:7]) (review the whole range)" end' "$f") || exit 1
    if [[ $out == stale:* ]] && [ "$(jq -r .head "$f")" != "$4" ] && same_lines "$2" "$4" "${5:-}"; then
      out=$(jq -r '"\(.level) \(.at) \(.head) high:\(.high // 0)"' "$f")
    fi
    [ -n "$skipped" ] && [[ $out == stale:* || $out != *high:0 ]] && out=$skipped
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
