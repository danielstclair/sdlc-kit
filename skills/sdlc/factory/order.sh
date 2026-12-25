# shellcheck shell=bash
# Which queued ticket goes next. Sourced by run.sh. A GitHub ticket's blockers are GitHub's own "blocked by" links and the
# `Blocked by #N` lines create-ticket writes in the body; while one is open, the factory leaves the ticket queued.

# shellcheck disable=SC2016
BLOCKERS_QUERY='query($o: String!, $r: String!, $n: Int!) { repository(owner: $o, name: $r) { issue(number: $n) {
  body blockedBy(first: 100) { nodes { number state repository { nameWithOwner } } } } } }'

body_blockers() {
  jq -r '.data.repository.issue.body // "" | split("\n")[]
    | capture("^[\\s>*-]*([0-9]+[.)]\\s+)?(\\[[ x]\\]\\s*)?[*]*blocked by[:*\\s]*(?<refs>#[0-9].*)"; "i").refs
    | gsub("\\([^)]*\\)"; "") | sub("[.]\\s.*"; "") | gsub("\\b(unlike|not|see|relate[sd]?)(\\s+(to|also|by|on|for|blocked|waiting|issues?|pr))*:?\\s+#[0-9]+((\\s|,|/|&|\\bor\\b|\\band\\b)+#[0-9]+)*"; ""; "i")
    | scan("(?:^|[^A-Za-z0-9_])#([0-9]+)")[]' | sort -un
}

open_refs() {
  local repo=$1 states fields='' n
  for n in $2; do fields+=" r$n: issueOrPullRequest(number: $n) { ... on Issue { number state } ... on PullRequest { number state } }"; done
  # shellcheck disable=SC2016
  states=$(gh api graphql -f o="${repo%/*}" -f r="${repo#*/}" -f query='query($o: String!, $r: String!) { repository(owner: $o, name: $r) {'"$fields"' } }' 2>&1) || { echo "$states"; return 1; }
  jq -r '.data.repository[] | select(.state == "OPEN") | "GH-\(.number)"' <<<"$states"
}

open_blockers() {
  local key=$1 repo issue refs
  repo=$(origin_repo "$2")
  issue=$(gh api graphql -f o="${repo%/*}" -f r="${repo#*/}" -F n="${key#GH-}" -f query="$BLOCKERS_QUERY" 2>&1) || { echo "$issue"; return 1; }
  jq -r --arg repo "$repo" '.data.repository.issue.blockedBy.nodes[] | select(.state == "OPEN")
    | if (.repository.nameWithOwner | ascii_downcase) == ($repo | ascii_downcase) then "GH-\(.number)" else "\(.repository.nameWithOwner)#\(.number)" end' <<<"$issue" || return 1
  refs=$(body_blockers <<<"$issue")
  [ -n "$refs" ] || return 0
  open_refs "$repo" "$refs"
}

record_blockers() {
  local found error=
  found=$(open_blockers "$1" "$(dir_of "$1")") || { error=${found:-no answer}; found=; }
  merge_run "$1" '.waits_for = ($found | split("\n") | map(select(. != "")) | unique) | .waits_error = (if $error == "" then null else ($error | split("\n") | last | sub("^.*gh: "; "")) end)' \
    --arg found "$found" --arg error "$error"
}

find_blockers() {
  local key
  for key in $(factory_keys); do
    [[ $key == GH-* ]] && [ "$(stage_of "$key")" = queued ] && [ "$(run_field "$key" continue)" != true ] || continue
    record_blockers "$key" &
  done
  wait
}

waits() {
  [ "$(run_field "$1" continue)" != true ] && jq -e '.waits_error != null or (.waits_for // []) != []' "$H/runs/$1.json" >/dev/null 2>&1
}

blockers_first() {
  local key wanted
  wanted=$(for key in $(factory_keys); do
    [ "$(stage_of "$key")" != queued ] || jq -r '(.waits_for // [])[], (.parked_for // [])[]' "$H/runs/$key.json" 2>/dev/null
  done)
  cut -f1 "$H/queue" | while read -r key; do
    if grep -qxF -- "$key" <<<"$wanted"; then echo "0 $key"; else echo "1 $key"; fi
  done | sort -s -n -k1,1 | cut -d' ' -f2
}

# shellcheck disable=SC2016,SC2034
WAITING='def behind($queued; $dir; $keys):
    ($keys + [$queued[] | select(.dir == $dir and (.key | IN($keys[]))) | (.waits_for // [])[], (.parked_for // [])[]] | unique) as $more
    | if $more == $keys then $keys else behind($queued; $dir; $more) end;
  def waiting($all; $past): . as $t
    | if .stage != "queued" then null
      elif (.parked_for // []) != [] then "waits for \(.parked_for | join(", "))"
      elif .continue == true then null
      elif .waits_error then "blockers could not be read: \(.waits_error)"
      elif (.waits_for // []) == [] then (if .shares then "waits for \(.shares.by), which changes \(.shares.file) too\(if .shares.unread then ": \(.shares.unread) cannot be read" else "" end)" else null end)
      elif behind([$all[] | select(.stage == "queued")]; .dir; .waits_for | unique) | index($t.key)
        then "waits for \(.waits_for | join(", ")) in a loop: remove one of the links"
      else "waits for " + ([.waits_for[] | . as $b
        | def same: .key == $b and .dir == $t.dir;
          if (startswith("GH-") | not) or any($all[]; same) then $b
          elif any($past[]; same and .stage == "ready") then "\($b) (its PR is not merged)"
          else "\($b) (not queued)" end] | join(", ")) end;'
