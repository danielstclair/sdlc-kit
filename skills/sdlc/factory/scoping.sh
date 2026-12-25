# shellcheck shell=bash
# The second, deeper look at a ticket the first scoping found unclear, sourced by run.sh. `scope` or `claim` prints
# `deep<TAB><notes>`; what the user has to decide becomes a question, and only the user's answer lets the ticket go on.
# On GitHub the settled ticket is written below the user's text, in a marked section that a later pass replaces unless
# somebody edited it.
SECTION='<!-- sdlc-factory: scoped'
SECTION_END='<!-- sdlc-factory: end -->'

verdict_of() { jq -r --arg d "$(dir_of "$1")" 'select(.dir == $d) | .verdict' "$(scope_path "$1" "$(dir_of "$1")").json" 2>/dev/null; }

unclear() { needs_scoping "$1" && [ -z "$(pr_of "$1")" ] && [ "$(verdict_of "$1")" = detail ]; }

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
  printf 'deep\t%s' "$notes"
}

repo_denies() {
  local rule
  while IFS= read -r rule; do
    rule=${rule#Bash(}
    ! rule_matches "${rule%)}" "$2" || return 0
  done < <(jq -r '.permissions.deny // [] | .[] | select(startswith("Bash("))' "$1/.claude/settings.json" 2>/dev/null)
  return 1
}

without_section() {
  awk -v open="$SECTION" -v close_="$SECTION_END" '
    index($0, open) == 1 { held = $0; body = ""; inside = 1; next }
    inside && $0 == close_ { print held "\n" body > "/dev/stderr"; inside = 0; next }
    inside { body = body $0 "\n"; next }
    { print }
    END { if (inside) print body }' 2>"$1"
}

write_ticket() {
  local key=$1 dir=$2 text=$3 n repo body kept old="$H/resume/$1.section" sum
  n=${key#GH-} repo=$(origin_repo "$dir")
  ! repo_denies "$dir" "gh issue edit $n" || { echo "$key: the repo's rules deny gh issue edit, so the ticket keeps its text" >&2; return 1; }
  body=$(gh issue view "$n" --repo "$repo" --json body --jq .body) || { echo "$key: cannot read the issue, so it keeps its text" >&2; return 1; }
  body=$(tr -d '\r' <<<"$body")
  kept=$(without_section "$old" <<<"$body")
  sum=$(sed -n '1s/.*scoped \([0-9]*\) .*/\1/p' "$old")
  [ -z "$sum" ] || [ "$sum" = "$(sed 1d "$old" | sum_of)" ] || kept+=$'\n\n'"$(sed 1d "$old")"
  {
    printf '%s\n\n%s %s -->\n%s\n%s\n' "$kept" "$SECTION" "$(sum_of <<<"$text")" "$text" "$SECTION_END"
  } | gh issue edit "$n" --repo "$repo" --body-file - >/dev/null || { echo "$key: the issue could not be edited, so it keeps its text" >&2; return 1; }
}

sum_of() { sed -e 's/[[:space:]]*$//' | awk 'NF { for (; blank > 0; blank--) print ""; print; next } { blank++ }' | cksum | cut -d' ' -f1; }

wait_for_blocker() {
  [[ $1 == GH-* ]] || return 1
  record_blockers "$1"
  waits "$1" || return 1
  disarm "$1"
  echo queued > "$H/stage/$1"
  write_state
}
