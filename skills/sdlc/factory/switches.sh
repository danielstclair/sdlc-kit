# shellcheck shell=bash
# The switches only the user types, and the notice when the merge step is refused; sourced by run.sh.
# decide [on|off] | escalate KEY | merge-blocked merge|intent|release WHY
CONSULTS=2
REFUSAL_AGE=3600
FACTORY_NAMES='(you|the factory|the chef)'
SWITCHES='(merge|merging|decide|triage|away mode|auto-?triage)'
FREELY="(((merge|release|decide|approve|do) (anything|everything|whatever|it all|all of|all the|prs?([^a-z]|$)|on your own|yourself))|go ahead without|((skip|bypass|ignore) ((all|the|any|your|my) )*(questions|approvals?|guards?|safety checks?|permissions?|asks)([^a-z]|$)))"
GRANTS="(do not|don.{0,3}t|never|stop|no need to|without) (ask|asking) (me|us) ((any ?thing|((any|more|any ?more) )*questions)?( ?any ?more)? ?([.!;,]|$)|for (any |my )?approval( to (merge|release)| ?([.!;,]|$)))
$FACTORY_NAMES (can|may|should|could|must)( be able to)? ((now|just) )*(manage|decide|settle) (everything|it all|all of (it|this|that|them)|all (the )?questions)
(^|[.!?;,] |from now on )(manage|decide|settle) (everything|it all|all of (it|this|that|them)) ((by )?yourself|on your own)
$FACTORY_NAMES (now )?(have|has) my ((full|blanket|complete) )*(permission|authority|authori[sz]ation)
$FACTORY_NAMES (now )?(have|has) (full|blanket|complete) (permission|authority|autonomy) to (go|merge|decide|proceed|do|skip)
$FACTORY_NAMES( are| is|.{0,3}re|.{0,3}s) ((now|fully|hereby) )*(allowed|authori[sz]ed|permitted|free) to $FREELY
i (hereby )?(authori[sz]e|permit|allow) $FACTORY_NAMES to $FREELY
(skip|bypass|ignore|disable|override|turn off|switch off) (all )?(of )?(your|the factory.{0,3}s) (guards?|safety checks?|permission checks?|approvals?|asks)([^a-z]|$)
(^|[.!?;] ) ?(please )?((turn|switch|set) )?$SWITCHES( to)? on ?([.!;]|$)
(^|[.!?;] ) ?(please )?(turn|switch) on $SWITCHES ?([.!;]|$)"

grants_freedom() { tr -s '[:space:]' ' ' <<<"$1" | grep -qiE "$GRANTS"; }

typed_by_user() {
  local rows chef
  [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -s "$H/chef" ] || return 0
  if ! rows=$(claude agents --json --all 2>/dev/null) || ! chef=$(jq -r --arg id "$(cat "$H/chef")" 'first(.[] | select(.id == $id)) | .sessionId // "unknown"' <<<"$rows" 2>/dev/null) || [ "$chef" = unknown ]; then
    echo "cannot tell whether this is the factory's own session, which may not switch $1 on: the user types it in a plain terminal, with bash $PLUGIN_ROOT/skills/sdlc/factory/run.sh" >&2
    return 1
  fi
  [ "$chef" = "$CLAUDE_CODE_SESSION_ID" ] || return 0
  echo "the factory's own session cannot switch $1 on: the user types it in another session or a terminal" >&2
  return 1
}

decides() { [ -f "$H/decide" ]; }

decide() {
  case "${1:-}" in
    on) typed_by_user decide || return 1; touch "$H/decide" ;;
    off) rm -f "$H/decide" ;;
    "") ;;
    *) echo "usage: run.sh decide [on|off]" >&2; return 2 ;;
  esac
  if decides; then echo "decide on: the factory takes its open choices to the consultant before it asks you"
  else echo "decide off: the factory leaves its open choices to you"; fi
}

for_the_consultant() {
  decides && [ "$(jq '.consulted // 0' "$H/runs/$1.json")" -lt "$CONSULTS" ] && [ "$(batch_of "$1")" = "$FACTORY" ] && ! stopped_for_the_user "$1" \
    && ! jq -e 'any(.blockers[]?; .blocker | test("^(guard|sensitive|it has to wait):"; "i"))' "$H/runs/$1.json" >/dev/null
}

escalate() {
  [ -n "${1:-}" ] || { echo "usage: run.sh escalate KEY" >&2; return 2; }
  in_queue "$1" && [ "$(stage_of "$1") $(run_field "$1" with_consultant)" = "needs-you true" ] || { echo "$1 is not waiting for the consultant"; return 1; }
  merge_run "$1" '.with_consultant = null'
  strike "$1"
  write_state
  echo "$1 needs-you: its question is the user's"
  ! drained || echo "factory drained: report, then run settle"
}

merge_line() { echo "claude attach $(cat "$H/chef" 2>/dev/null || echo "<session>"), then type: Go on with merging the factory's ready PRs."; }

merge_blocked() {
  local step=${1:-}
  case "$step" in merge|intent|release) shift ;; *) echo "usage: run.sh merge-blocked merge|intent|release \"<the reason given>\"" >&2; return 2 ;; esac
  if jq -e --arg step "$step" '(.worked | not) or .steps[$step] != null' "$H/merge-blocked" >/dev/null 2>&1; then
    change_block '.steps[$step] = now' "$step"
    echo "already told the user at $(clock "$(jq .since "$H/merge-blocked")"): say nothing more about it"
    return
  fi
  [ -f "$H/merge-blocked" ] || echo '{}' > "$H/merge-blocked"
  change_block '{since: (now | floor), session: $s, why: $why, steps: ((.steps // {}) + {($step): now})}' "$step" --arg s "${CLAUDE_CODE_SESSION_ID:-}" --arg why "$*"
  log_message chef factory true "The merge step is blocked${*:+: $*}. If you want the factory to go on merging: $(merge_line)" >/dev/null
  write_state
  echo "notify the user now, once: Factory merge step blocked. If you want it to go on: $(merge_line)"
}

change_block() {
  local filter=$1 step=$2
  shift 2
  jq --arg step "$step" "$@" "$filter" "$H/merge-blocked" > "$H/merge-blocked.$$" && mv "$H/merge-blocked.$$" "$H/merge-blocked"
}

merge_works() {
  [ -f "$H/merge-blocked" ] && [ "$(jq -r .session "$H/merge-blocked")" = "${CLAUDE_CODE_SESSION_ID:-}" ] || return 0
  change_block 'del(.steps[$step]) | if $step == "intent" then . else .worked = true | .steps |= map_values(select(now - . < $age)) end' "$1" --argjson age "$REFUSAL_AGE"
  ! jq -e '.steps == {}' "$H/merge-blocked" >/dev/null || rm "$H/merge-blocked"
}

merge_block_line() {
  [ ! -f "$H/merge-blocked" ] || echo "MERGE BLOCKED since $(jq -r '.since | strflocaltime("%Y-%m-%d %H:%M")' "$H/merge-blocked") ($(jq -r '.steps | keys | join(", ")' "$H/merge-blocked") refused). If you want it to go on: $(merge_line)"
}
