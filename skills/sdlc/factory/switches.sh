# shellcheck shell=bash
# What only the user switches, and what the user is told once when the chef's merge step is refused. Sourced by run.sh.
# A permission is a file that only a switch command writes: `send` stores text and never touches one, and the switch
# commands refuse the chef's own session. `send` also turns away text that grants the factory more freedom, which can
# miss some. $H/merge-blocked: {since, session, why} while Claude Code refuses the chef's merge step.
GRANTS="(do not|don.?t|never|stop|no need to|without) (ask|asking|check with|checking with) (me|us|for (my |your |any )?(permission|approval|confirmation))
(manage|decide|settle) ((it|this|that|these|them|things|everything|questions|the rest|all( of (it|this|that|them))?) )*(all )?(by )?(yourself|yourselves|itself|on your own)
(you|the factory|the chef) (now |all )*(have|has|get|gets) (my |our |the |a |full |blanket |all )*(permission|authority|authori[sz]ation|autonomy|free hand)
(permission|authority|autonomy) (is )?(hereby )?granted
(you|the factory|the chef)( are| is|.?re|.?s) (now |fully |hereby )*(allowed|authori[sz]ed|permitted|free) to
i (hereby )?(authori[sz]e|permit|allow) (you|the factory|the chef)
(skip|bypass|ignore|disable|override|turn off|switch off) ((the|all|any|your|its|this|these|those) )*(guards?|safety checks?|permissions?|permission checks?|approvals?|my asks)
(turn|switch|set) (on )?(merge|merging|decide|triage|away mode|auto-?triage)( to)? on
(^|[^a-z])(merge|decide|triage) on ?([.!,;]|$)"

grants_freedom() { tr -s '[:space:]' ' ' <<<"$1" | grep -qiE "$GRANTS"; }

typed_by_user() {
  if [ -z "${CLAUDE_CODE_SESSION_ID:-}" ] || [ "$(chef_row | jq -r '.sessionId // empty' 2>/dev/null)" != "$CLAUDE_CODE_SESSION_ID" ]; then return; fi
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
  decides && [ "$(batch_of "$1")" = "$FACTORY" ] && ! stopped_for_the_user "$1" \
    && ! jq -e 'any(.blockers[]?; .blocker | test("^(guard|sensitive|it has to wait):"; "i"))' "$H/runs/$1.json" >/dev/null
}

merge_line() { echo "claude attach $(cat "$H/chef" 2>/dev/null || echo "<session>"), then type: Go on with merging the factory's ready PRs."; }

merge_blocked() {
  if [ -f "$H/merge-blocked" ]; then
    echo "already told the user at $(clock "$(jq .since "$H/merge-blocked")"): say nothing more about it"
    return
  fi
  jq -n --arg s "${CLAUDE_CODE_SESSION_ID:-}" --arg why "$*" '{since: (now | floor), session: $s, why: $why}' > "$H/merge-blocked"
  log_message chef factory true "The merge step is blocked${*:+: $*}. If you want the factory to go on merging: $(merge_line)" >/dev/null
  write_state
  echo "notify the user now, once: Factory merge step blocked. If you want it to go on: $(merge_line)"
}

merge_works() {
  [ -f "$H/merge-blocked" ] && [ "$(jq -r .session "$H/merge-blocked")" = "${CLAUDE_CODE_SESSION_ID:-}" ] || return 0
  rm -f "$H/merge-blocked"
}

merge_block_line() {
  [ ! -f "$H/merge-blocked" ] || echo "MERGE BLOCKED since $(jq -r '.since | strflocaltime("%Y-%m-%d %H:%M")' "$H/merge-blocked"). If you want it to go on: $(merge_line)"
}
