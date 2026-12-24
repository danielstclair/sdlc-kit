#!/usr/bin/env bash
set -uo pipefail
shopt -s nullglob
. "$(dirname "$0")/../lib.sh"

KIT="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}"
LOG="$KIT/stc-mode-runs.jsonl"
TRANSCRIPTS="${STC_MODE_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
OUTCOMES=" ok retried failed replanned handoff "
usage() {
  echo "usage: run.sh on <slug> <repo-dir> | off <slug> | dir <slug>
       run.sh log <slug> <step> <skill> <fork|inline|handoff> <model> <ok|retried|failed|replanned|handoff>
       run.sh usage <transcript.jsonl> [since-iso] | report [slug]" >&2
  exit 1
}
now() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }

usage_of() {
  local since=$1; shift
  jq -Rnc --arg since "$since" '
    [inputs | fromjson? | select(.message.usage? and ((.timestamp // "") >= $since))]
    | unique_by(.message.id) | map(.message.usage)
    | {input: (map(.input_tokens // 0) | add // 0),
       cache_read: (map(.cache_read_input_tokens // 0) | add // 0),
       cache_write: (map(.cache_creation_input_tokens // 0) | add // 0),
       output: (map(.output_tokens // 0) | add // 0)}' "$@"
}

transcript_of() {
  local hits=("$TRANSCRIPTS"/*/*.jsonl)
  [ ${#hits[@]} -gt 0 ] || return 0
  local f
  grep -lF -e "chain/run.sh on $1 " -e "stc-mode/run.sh on $1 " "${hits[@]}" 2>/dev/null | while IFS= read -r f; do
    printf '%s\t%s\n' "$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")" "$f"
  done | sort -rn | head -1 | cut -f2-
}

step_tokens() {
  local since_file="$KIT/stc-mode/$1/since" main since
  [ -f "$since_file" ] || { echo null; return; }
  since="$(cat "$since_file")"
  now > "$since_file"
  main="$(transcript_of "$1")"
  [ -n "$main" ] || { echo null; return; }
  json_or_null "$(usage_of "$since" "$main" "${main%.jsonl}"/subagents/*.jsonl 2>/dev/null)"
}

json_or_null() {
  if [ -n "$1" ] && jq -e . <<<"$1" >/dev/null 2>&1; then echo "$1"; else echo null; fi
}

case "${1:-}" in
  on)
    [ $# -eq 3 ] || usage
    arm_marker "stc-mode-$2.run" "$3" || exit 1
    mkdir -p "$KIT/stc-mode/$2"
    now > "$KIT/stc-mode/$2/since"
    ;;
  off)
    [ $# -eq 2 ] || usage
    disarm_marker "stc-mode-$2.run"
    rm -f "$KIT/stc-mode/$2/since"
    ;;
  dir)
    [ $# -eq 2 ] || usage
    mkdir -p "$KIT/stc-mode/$2"
    echo "$KIT/stc-mode/$2"
    ;;
  log)
    [ $# -eq 7 ] || usage
    [[ $3 =~ ^[0-9]+$ ]] || usage
    case "$5" in fork|inline|handoff) ;; *) usage ;; esac
    case "$OUTCOMES" in *" $7 "*) ;; *) usage ;; esac
    mkdir -p "$KIT"
    jq -cn --arg ts "$(now)" --arg run "$2" --argjson step "$3" --arg skill "$4" --arg mode "$5" \
      --arg model "$6" --arg outcome "$7" --argjson tokens "$(step_tokens "$2")" \
      '{ts: $ts, run: $run, step: $step, skill: $skill, mode: $mode, model: $model, outcome: $outcome, tokens: $tokens}' >> "$LOG"
    ;;
  usage)
    [ $# -ge 2 ] && [ $# -le 3 ] || usage
    main="$2"
    [ -f "$main" ] || { echo "run.sh: no transcript at $main" >&2; exit 1; }
    usage_of "${3:-}" "$main" "${main%.jsonl}"/subagents/*.jsonl 2>/dev/null
    ;;
  report)
    [ -f "$LOG" ] || { echo "no runs logged yet ($LOG)"; exit 0; }
    jq -sr --arg only "${2:-}" '
      map(select($only == "" or .run == $only)) | group_by(.run)[]
      | (map(.tokens // {}) | {input: (map(.input // 0) | add), cache_read: (map(.cache_read // 0) | add),
          cache_write: (map(.cache_write // 0) | add), output: (map(.output // 0) | add)}) as $t
      | "\(.[0].run)\t\(length) steps\t\(map(.outcome) | unique | join(","))\tin \($t.input) · cache read \($t.cache_read) · cache write \($t.cache_write) · out \($t.output)\tunmeasured steps \(map(select(.tokens == null)) | length)"' "$LOG"
    ;;
  *) usage ;;
esac
