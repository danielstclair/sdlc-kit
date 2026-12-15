#!/usr/bin/env bash
#   run.sh on <slug> <repo-dir>    arm the guard for <repo-dir> and its worktrees; prints the marker path
#   run.sh off <slug>              disarm; prints the run's guard denials
#   run.sh log <slug> <step> <skill> <mode> <model> <outcome> [tokens]
#                                  append one routing decision to $SDLC_KIT_HOME/stc-mode-runs.jsonl
#   run.sh dir <slug>              print the run's state dir (plan.md lives there)
set -uo pipefail

G="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"
HOME_DIR="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}"
usage() { sed -n '2,6p' "$0" >&2; exit 1; }

case "${1:-}" in
  on)
    [ $# -eq 3 ] || usage
    common="$(git -C "$3" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || { echo "run.sh: $3 is not a git repo" >&2; exit 1; }
    mkdir -p "$G" "$HOME_DIR/stc-mode/$2"
    echo "$common" > "$G/stc-mode-$2.run"
    echo "$G/stc-mode-$2.run"
    ;;
  off)
    [ $# -eq 2 ] || usage
    [ -f "$G/stc-mode-$2.denied" ] && cat "$G/stc-mode-$2.denied"
    rm -f "$G/stc-mode-$2.run" "$G/stc-mode-$2.denied" "$G/stc-mode-$2.allow-workflows"
    ;;
  log)
    [ $# -ge 7 ] && [ $# -le 8 ] || usage
    case "$5" in fork|inline|handoff) ;; *) echo "run.sh: mode must be fork, inline or handoff" >&2; exit 1 ;; esac
    mkdir -p "$HOME_DIR"
    jq -cn --arg run "$2" --argjson step "$3" --arg skill "$4" --arg mode "$5" --arg model "$6" --arg outcome "$7" \
      --arg tokens "${8:-}" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{ts: $ts, run: $run, step: $step, skill: $skill, mode: $mode, model: $model, outcome: $outcome,
        tokens: (if $tokens == "" then null else ($tokens | tonumber) end)}' >> "$HOME_DIR/stc-mode-runs.jsonl"
    ;;
  dir)
    [ $# -eq 2 ] || usage
    mkdir -p "$HOME_DIR/stc-mode/$2"
    echo "$HOME_DIR/stc-mode/$2"
    ;;
  *) usage ;;
esac
