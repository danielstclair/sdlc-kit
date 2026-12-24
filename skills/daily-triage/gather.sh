#!/usr/bin/env bash
set -uo pipefail
sdlc="$(cd "$(dirname "$0")/../sdlc" && pwd)"
. "$sdlc/lib.sh"

factory=${SDLC_FACTORY_HOME:-$HOME/.claude/sdlc-factory}
team=${AGENT_TEAM_HOME:-$HOME/.claude/agent-team}
today=$(date +%F)

section() { printf '\n=== %s\n' "$1"; }
skip() { printf 'SKIP %s: %s\n' "$1" "$(printf '%s' "$2" | head -1 | cut -c1-160)"; }

sous_bin=$(command -v sous || ls "$HOME/Applications/Sous.app/Contents/Helpers/sous" /Applications/Sous.app/Contents/Helpers/sous 2>/dev/null | head -1)

sous_rows() {
  local name=$1 filter=$2 out
  shift 2
  if out=$("$sous_bin" "$@" 2>&1) && printf '%s' "$out" | jq -e 'type == "array"' >/dev/null 2>&1; then
    printf '%s' "$out" | jq -r "$filter"
  else
    skip "$name" "$out"
  fi
}

section "today"
date '+%A %Y-%m-%d %H:%M %Z'
echo "generated_at $(date +%Y-%m-%dT%H:%M:%S%z | sed -E 's/([0-9]{2})([0-9]{2})$/\1:\2/')"

pr_filter='.[] | ["\(.repo)#\(.number)", .author, .head, "ci=\(.ci // "none")", "review=\(.review // "none")", (if .draft then "draft" else "open" end), (.updated_at // "")[0:10], ([.tasks[]?.id] | join(",")), .title] | join(" | ")'

if [ -z "$sous_bin" ]; then
  section "sous"
  skip "sous" "not on PATH or in Sous.app"
elif ! projects=$("$sous_bin" projects 2>&1) || ! printf '%s' "$projects" | jq -e 'type == "array"' >/dev/null 2>&1; then
  section "sous"
  skip "sous" "$projects"
else
  printf '%s' "$projects" | jq -r '.[] | "\(.key)\t\(.jira != null)\t\([.lanes[]? | "\(.name)=\(.status)"] | join(" > "))"' |
    while IFS=$'\t' read -r key jira lanes; do
      section "sous tasks $key (id | type | lane/status | due | priority | parent | labels | title)"
      echo "lanes in board order: ${lanes:-unknown}"
      if [ "$jira" = true ]; then
        sous_rows "sous tasks $key" '.[] | [.id, (.issue_type // .type), "\(.lane)/\(.status)", (.due // "-"), .priority, (.parent // "-"), (.labels // [] | join(",")), .title] | join(" | ")' tasks "$key" --mine
      else
        sous_rows "sous tasks $key" '.[] | [.id, (.issue_type // .type), "\(.lane)/\(.status)", (.due // "-"), .priority, (.parent // "-"), (.labels // [] | join(",")), .title] | join(" | ")' tasks "$key"
      fi
    done

  section "review requested (repo#n | author | branch | ci | review | draft | updated | tasks | title)"
  sous_rows "github review requests" "$pr_filter" gh prs --review-requested

  section "my PRs (repo#n | author | branch | ci | review | draft | updated | tasks | title)"
  sous_rows "github my PRs" "$pr_filter" gh prs --mine
fi

section "github issues assigned to me (key | repo | updated | labels | url | title)"
if ! command -v gh >/dev/null; then
  skip "github issues" "gh not on PATH"
elif out=$(gh search issues --assignee=@me --state=open --sort=updated --limit 20 --json number,title,url,repository,labels,updatedAt \
  --jq '.[] | ["GH-\(.number)", .repository.nameWithOwner, .updatedAt[0:10], ([.labels[].name] | join(",")), .url, .title] | join(" | ")' 2>&1); then
  printf '%s\n' "${out:-(none)}"
else
  skip "github issues" "$out"
fi

mode=$(cat "$factory/mode" 2>/dev/null || echo off)
section "sdlc-factory (key | stage | run | pr | pr state | first blocker)"
echo "factory: $mode$([ "$mode" = draining ] && [ "$(wc -l < "$factory/strikes" 2>/dev/null || echo 0)" -ge 3 ] && echo " after 3 tickets in a row needed you: $(paste -sd' ' "$factory/strikes")")"
if [ "$mode" != off ] && [ -f "$factory/watch" ]; then
  while read -r dir; do
    project=$(sous_project "$dir")
    echo "watching $(origin_repo "$dir") | $(bash "$sdlc/tracker.sh" "$dir") | ${project:--}"
  done < "$factory/watch"
fi
if ls "$factory"/stage/* >/dev/null 2>&1; then
  for f in "$factory"/stage/*; do
    key=${f##*/}
    stage=$(cat "$f")
    run=$factory/runs/$key.json
    [ -f "$run" ] || run=/dev/null
    pr=$(jq -r '.handoff.pr // ""' "$run" 2>/dev/null)
    state=-
    if [ -n "$pr" ] && [ "$stage" != cancelled ] && [ "$stage" != "done" ]; then
      state=$([ -n "$sous_bin" ] && "$sous_bin" gh pr "$pr" 2>/dev/null | jq -r '"\(.state) ci=\(.ci // "none") review=\(.review // "none")"' 2>/dev/null)
      [ -n "$state" ] || state=$(gh pr view "$pr" --json state,reviewDecision -q '"\(.state | ascii_downcase) review=\(.reviewDecision | ascii_downcase)"' 2>/dev/null)
      state=${state:-unknown}
    fi
    parked=
    [ "$stage" = queued ] && [ "$mode" = off ] && awk -F'\t' -v k="$key" '$1 == k && $3 == "factory" { f = 1 } END { exit !f }' "$factory/queue" 2>/dev/null && parked=parked
    jq -rn --arg parked "$parked" --arg key "$key" --arg stage "$stage" --arg pr "${pr:--}" --arg state "$state" --slurpfile r "$run" \
      '($r[0] // {}) as $r | [$key, $stage, (if $r.ended then "ended \($r.ended | floor | todate | .[0:10])" elif $parked != "" then $parked else "live" end), $pr, $state, ((($r.blockers // [])[0].blocker // "-") | .[0:160])] | join(" | ")'
  done
else
  skip "sdlc-factory" "no $factory/stage/*"
fi

section "live Claude sessions (pid | status | name | cwd)"
found=
for f in "$HOME"/.claude/sessions/*.json; do
  [ -e "$f" ] || continue
  pid=$(jq -r '.pid' "$f" 2>/dev/null)
  kill -0 "$pid" 2>/dev/null || continue
  started=$(jq -r '.procStart // ""' "$f" | xargs)
  if [ -n "$started" ] && [ "$(TZ=UTC ps -p "$pid" -o lstart= | xargs)" != "$started" ]; then continue; fi
  jq -r '[.pid, (.status // "-"), (.name // "-"), .cwd] | join(" | ")' "$f"
  found=1
done
[ -n "$found" ] || echo "(none)"

section "agent-team briefs"
if ls "$team"/*/brief.md >/dev/null 2>&1; then
  for b in "$team"/*/brief.md; do
    echo "--- ${b%/brief.md} (modified $(date -r "$b" +%F))"
    head -8 "$b"
  done
else
  skip "agent-team" "no $team/*/brief.md"
fi

planning=${DAILY_TRIAGE_PLANNING_DIR:-}
if [ -z "$planning" ] && { [ -f now/todo.md ] || [ -d plans ]; }; then planning=$PWD; fi
if [ -z "$planning" ] || [ ! -d "$planning" ]; then
  section "planning"
  skip "planning" "${planning:-no DAILY_TRIAGE_PLANNING_DIR, and the current dir has no now/todo.md or plans/}"
  exit 0
fi

section "todo: open items in the first section of now/todo.md"
if [ -f "$planning/now/todo.md" ]; then
  awk '/^## /{n++} n==1 && (/^## / || /^ *- \[ \]/)' "$planning/now/todo.md"
else
  skip "todo" "no $planning/now/todo.md"
fi

section "follow-ups: open rows of now/follow-ups.md"
if [ -f "$planning/now/follow-ups.md" ]; then
  grep '^|' "$planning/now/follow-ups.md" | grep -viE '\|[[:space:]]*(done|closed)[[:space:]]*\|[[:space:]]*$'
else
  skip "follow-ups" "no $planning/now/follow-ups.md"
fi

quarter=$(awk -F'|' '/^\| `20[0-9][0-9]-Q[1-4]`/ { gsub(/[` ]/, "", $2); gsub(/^ +| +$/, "", $4); gsub(/^ +| +$/, "", $5); print $2 "|" $4 "|" $5 }' "$planning/CLAUDE.md" 2>/dev/null |
  while IFS='|' read -r q start end; do
    s=$(date -j -f '%b %d, %Y' "$start" +%F 2>/dev/null || date -d "$start" +%F 2>/dev/null) || continue
    e=$(date -j -f '%b %d, %Y' "$end" +%F 2>/dev/null || date -d "$end" +%F 2>/dev/null) || continue
    if [[ ! "$today" < "$s" && ! "$today" > "$e" ]]; then echo "$q"; fi
  done | head -1)
plan=$planning/plans/$quarter-plan.md
[ -n "$quarter" ] && [ -f "$plan" ] || plan=$(ls "$planning"/plans/*-plan.md 2>/dev/null | sort | tail -1)
section "plan ${plan##*/} (fiscal quarter from CLAUDE.md: ${quarter:-none, newest plan}): Committed, parallel lanes, Stretch"
if [ -n "$plan" ] && [ -f "$plan" ]; then
  LC_ALL=C awk '/^## Committed/{p=1} /^## Deferred/{p=0} p && /^##/ {print; if (/^### /) {getline; if (/^[^ -~]/ && !(/ · / && /→/)) print substr($0, 1, 220)}}' "$plan"
else
  skip "plan" "no $planning/plans/*-plan.md"
fi

weekly=$(ls "$planning"/weekly/*.md 2>/dev/null | sort | tail -1)
section "weekly ${weekly##*/}: Blockers and Next Week"
if [ -n "$weekly" ]; then
  awk '/^## /{p=($0 ~ /^## (Blockers|Next Week)/)} p' "$weekly"
else
  skip "weekly" "no $planning/weekly/*.md"
fi
