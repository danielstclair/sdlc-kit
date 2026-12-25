# shellcheck shell=bash
# The second, deeper look at a ticket the first scoping found unclear, sourced by run.sh. `scope` or `claim` prints
# `deep<TAB><notes>`; what the user has to decide becomes a question, and only the user's answer lets the ticket go on.
# On GitHub the settled ticket is written below the user's text, in a marked section that a later pass replaces unless
# somebody edited it.
SECTION='<!-- sdlc-factory: scoped'
SECTION_END='<!-- sdlc-factory: end -->'

verdict_of() { jq -r --arg d "$(dir_of "$1")" 'select(.dir == $d) | .verdict' "$(scope_path "$1" "$(dir_of "$1")").json" 2>/dev/null; }

unclear() { needs_scoping "$1" && [ -z "$(pr_of "$1")" ] && [ "$(verdict_of "$1")" = detail ] && [ "$(run_field "$1" cooked)" != true ]; }

only_answers_missing() { unclear "$1" && jq -e '(.questions // []) != []' "$(scope_path "$1" "$(dir_of "$1")").json" >/dev/null; }

deep_notes() {
  local key=$1 notes="$H/resume/$1.md"
  {
    printf '# Scope %s again, in depth\nTicket format: %s\n\n## The look before this one\n' "$key" "$PLUGIN_ROOT/skills/create-ticket/template.md"
    jq -r '.why, (.questions // [] | .[] | "- " + .)' "$(scope_path "$key" "$(dir_of "$key")").json"
    printf '\n## Messages, oldest first\n'
    conversation "$key"
  } > "$notes"
  answered "$key"
  jq -n now > "$H/resume/$key.read"
  printf 'deep\t%s' "$notes"
}

repo_denies() {
  local rule kinds='.permissions.deny'
  { is_away && [ "$(guard_profile)" = relaxed ] && [ "$(cat "$(guard_switches)/rules" 2>/dev/null)" != on ]; } || kinds+=', .permissions.ask'
  while IFS= read -r rule; do
    rule=${rule#Bash(}
    ! rule_matches "${rule%)}" "$2" || return 0
  done < <(jq -r "($kinds)"' // [] | .[] | select(startswith("Bash("))' "$1/.claude/settings.json" 2>/dev/null)
  return 1
}

without_section() {
  awk -v open="$SECTION" -v close_="$SECTION_END" '
    index($0, open) == 1 { if (inside) print held "\n" body > "/dev/stderr"; held = $0; body = ""; inside = 1; next }
    inside && $0 == close_ { print held "\n" body > "/dev/stderr"; inside = 0; next }
    inside { body = body $0 "\n"; next }
    { print }
    END { if (inside) print body }' 2>"$1"
}

write_ticket() {
  local key=$1 dir=$2 text=$3 n repo body kept old="$H/resume/$1.section" sum
  [[ $key == GH-* ]] || return 1
  n=${key#GH-} repo=$(origin_repo "$dir")
  ! repo_denies "$dir" "gh issue edit $n --repo $repo --body-file -" || { echo "$key: the repo's rules deny gh issue edit, so the ticket keeps its text" >&2; return 1; }
  body=$(gh issue view "$n" --repo "$repo" --json body --jq .body) || { echo "$key: cannot read the issue, so it keeps its text" >&2; return 1; }
  if ! body=$(tr -d '\r' <<<"$body") || ! kept=$(without_section "$old" <<<"$body") || { [[ $body == *[![:space:]]* ]] && [ -z "$kept" ] && [ ! -s "$old" ]; }; then
    echo "$key: its own text could not be set apart, so the ticket keeps its text" >&2; return 1
  fi
  sum=$(sed -n '1s/.*scoped \([0-9]*\) .*/\1/p' "$old")
  [ ! -s "$old" ] || [ "$sum" = "$(sed 1d "$old" | sum_of)" ] || kept+=$'\n\n'"$(sed "/^$SECTION/d" "$old")"
  {
    printf '%s\n\n%s %s -->\n%s\n%s\n' "$kept" "$SECTION" "$(sum_of <<<"$text")" "$text" "$SECTION_END"
  } | gh issue edit "$n" --repo "$repo" --body-file - >/dev/null || { echo "$key: the issue could not be edited, so it keeps its text" >&2; return 1; }
}

sum_of() { sed -e 's/[[:space:]]*$//' | awk 'NF { for (; blank > 0; blank--) print ""; print; next } { blank++ }' | cksum | cut -d' ' -f1; }

blocker_lines() {
  local start='^[^[:alpha:]]*(\[x\][^[:alpha:]]*)?blocked by'
  grep -iE "$start" <<<"$1" | grep -viE "${start}[:*_[:space:]]*(none|nothing|n/a)([^[:alnum:]#][^#]*)?$"
}

unread_blockers() {
  local lines
  lines=$(blocker_lines "$2") || return 1
  [[ $1 == GH-* ]] || return 0
  grep -qviE '^[[:space:]>*-]*blocked by[:*[:space:]]*#[0-9]+(([,;[:space:]]|and[[:space:]])+#[0-9]+)*[.[:space:]]*$' <<<"$lines"
}

settle_ticket() {
  local key=$1 line refs open written=false
  ! write_ticket "$@" || written=true
  if ! unread_blockers "$key" "$3"; then
    if [ $written = true ] && [ "$(batch_of "$key")" = "$FACTORY" ]; then
      wait_for_blocker "$key" "$2" || return 1
      echo "$key good, but it waits for $(jq -r '.waits_error // (.waits_for | join(", "))' "$H/runs/$key.json")"
      return
    fi
    refs=$(jq -n --arg b "$3" '{data: {repository: {issue: {body: $b}}}}' | body_blockers)
    [ -n "$refs" ] || return 1
    ! open=$(open_refs "$(origin_repo "$2")" "$refs") || [ -n "$open" ] || return 1
  fi
  claimed_from "$key" "$2" || return 1
  line=$(blocker_lines "$3" | paste -sd' ' -)
  merge_run "$key" '.no_strike = true'
  echo "$key detail: it has to wait: $line"
  finish "$key" <<<"SDLC-HANDOFF: $(jq -cn --arg k "$key" --arg l "$line" '{pr: "", ci: "none", ticket: {moved: true}, blockers: [{blocker: "it has to wait: \($l)", fix: "/sdlc retry \($k) once that is done"}]}')"
}

wait_for_blocker() {
  record_blockers "$1"
  waits "$1" && claimed_from "$1" "$2" || return 1
  disarm "$1"
  echo queued > "$H/stage/$1"
  write_state
}
