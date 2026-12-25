#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
B="$PLUGIN/skills/sdlc/board.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
export PLUGIN B T PATH="$T/bin:$PATH" SDLC_CONFIG_HOME="$T/userconfig"
unset SDLC_TRACKER
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$T/gh.log"
case "$*" in
  "project field-list"*) [ ! -f "$T/noscope" ] && cat "$T/fields.json" || { echo "missing required scopes [read:project]" >&2; exit 1; } ;;
  "project item-list"*is:draft*) cat "$T/drafts.json" ;;
  "project item-list"*) cat "$T/items.json" ;;
  "project item-add"*) [ ! -f "$T/added.json" ] || mv "$T/added.json" "$T/card.json" ;;
  "api graphql"*) cat "$T/card.json" ;;
esac
EOF
chmod +x "$T/bin/gh"
git init -q -b main "$T/app"
git -C "$T/app" remote add origin https://github.com/Org/app.git
git -C "$T/app" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir "$T/app/.claude"
config() { echo "$1" > "$T/app/.claude/sdlc.json"; }
columns() { jq -n '{fields: [{name: "Title"}, {name: "Status", options: [$ARGS.positional[] | {name: .}]}, {name: "Priority", options: [{name: "P0"}, {name: "P1"}]}]}' --args "$@" > "$T/fields.json"; }
card() { jq -n --arg s "$1" --argjson p "${2:-3}" '{data: {repository: {issue: {projectItems: {nodes: [{project: {number: 9, owner: {login: "org"}}, status: {name: "Done"}}, {project: {number: $p, owner: {login: "org"}}, status: {name: $s}}]}}}}}' > "$T/card.json"; }
issue() { jq -cn --argjson n "$1" --arg s "$2" --arg r "$3" --arg p "$4" '{content: {type: "Issue", number: $n, repository: $r}, status: $s} + (if $p == "" then {} else {priority: $p} end)'; }
moved() { grep -c "project item-edit" "$T/gh.log" 2>/dev/null; }

echo "# no board"
config '{"tracker":"github"}'
check "says so and calls nothing" '[ "$(bash $B $T/app move GH-1 start)" = "no board" ] && [ ! -f $T/gh.log ]'

echo "# config location"
columns Backlog "To Do" Done
echo '{"items":[]}' | tee "$T/items.json" > "$T/drafts.json"
mkdir "$T/app/.sdlc"; echo '{"github":{"project":"org/7"}}' > "$T/app/.sdlc/config.json"
check "a board set in .sdlc/config.json is found" 'bash $B $T/app ready factory-ready >/dev/null 2>&1; grep -q "field-list 7 --owner org" $T/gh.log'
rm -r "$T/app/.sdlc" "$T/gh.log"

config '{"tracker":"github","github":{"project":"org/3"}}'
columns Backlog "To Do" "In Progress" "In Review" Done
echo "# ready"
{ issue 8 "To Do" org/app ""; issue 5 "To Do" org/app P1; issue 7 "To Do" org/app P0; issue 2 Backlog org/app P0; issue 3 "To Do" org/other P0; } | jq -s '{items: .}' > "$T/items.json"
echo '{"items":[{"title":"Idea","status":"To Do"},{"title":"Later","status":"Backlog"}]}' > "$T/drafts.json"
out=$(bash "$B" "$T/app" ready factory-ready 2>"$T/err")
check "this repo's cards in the ready column, by priority then oldest" '[ "$(paste -sd" " - <<<"$out")" = "GH-7 GH-5 GH-8" ]'
check "asks GitHub only for open issues with the label" 'grep -q "is:issue is:open label:\"factory-ready\"" $T/gh.log'
check "unlabelled lists cards without the label, drafts left out" '[ "$(bash $B $T/app ready factory-ready unlabelled 2>$T/err2 | head -1)" = GH-7 ] && [ ! -s $T/err2 ] && grep -q "is:open -label:\"factory-ready\"" $T/gh.log'
check "names draft cards waiting there" 'grep -q "skip draft card \"Idea\"" $T/err && ! grep -q Later $T/err'
config '{"tracker":"github","github":{"project":"org/3","ready":"backlog"}}'
check "github.ready names another column" '[ "$(bash $B $T/app ready factory-ready 2>/dev/null)" = GH-2 ]'
config '{"tracker":"github","github":{"project":"org/3","ready":["Backlog","To Do"]}}'
check "github.ready as a list takes every named column, by priority then oldest" '[ "$(bash $B $T/app ready factory-ready 2>$T/err | paste -sd" " -)" = "GH-2 GH-7 GH-5 GH-8" ] && grep -q Idea $T/err && grep -q Later $T/err'
config '{"tracker":"github","github":{"project":"org/3"}}'
columns Icebox Done
check "no ready column is an error, not everything" '! bash $B $T/app ready factory-ready >$T/out 2>$T/err && [ ! -s $T/out ] && grep -q github.ready $T/err'
columns Backlog Todo "In Progress" "In Review" Done
touch "$T/noscope"
check "an unreadable board is an error" '! bash $B $T/app ready factory-ready 2>$T/err && grep -q "read:project" $T/err'
rm "$T/noscope"

echo "# move"
card Todo
check "start, review and done reach their columns" 'for m in "start:In Progress" "review:In Review" "done:Done"; do [ "$(bash $B $T/app move GH-7 ${m%%:*})" = "GH-7 is in ${m#*:}" ] || exit 1; done; grep -q -- "item-edit 3 --owner org --url https://github.com/Org/app/issues/7 --field Status --value In Review" $T/gh.log'
card "In Review"; before=$(moved)
check "a card never moves back" '[ "$(bash $B $T/app move GH-7 start)" = "GH-7 is in In Review" ] && [ "$(moved)" = $before ]'
card Todo 4
check "an issue on another board is left alone" 'bash $B $T/app move GH-7 start | grep -q "not on project org/3" && [ "$(moved)" = $before ]'
columns Todo "In Progress" Done; card "In Progress"
check "no matching column keeps the card" 'bash $B $T/app move GH-7 review | grep -q "stays in In Progress" && [ "$(moved)" = $before ]'
git -C "$T/app" worktree add -q "$T/wt" -b x; card Todo
check "works from a worktree without the config file" 'bash $B $T/wt move GH-7 start | grep -q "In Progress"'

echo "# add"
added() { grep -c "project item-add" "$T/gh.log"; }
later() { card "$1" "${2:-3}"; mv "$T/card.json" "$T/added.json"; card Todo 4; }
columns Backlog Todo Done; later ""
check "an issue not there yet is added, in Backlog" '[ "$(bash $B $T/app add https://github.com/org/app/issues/12)" = "GH-12 is in Backlog" ] && grep -q -- "item-add 3 --owner org --url https://github.com/Org/app/issues/12$" $T/gh.log && grep -q -- "issues/12 --field Status --value Backlog" $T/gh.log'
later Todo; before=$(moved)
check "the column the board gives it stays" '[ "$(bash $B $T/app add 12)" = "GH-12 is in Todo" ] && [ "$(moved)" = $before ]'
card Done; before=$(added)
check "one already there is left where it is" '[ "$(bash $B $T/app add GH-12)" = "GH-12 is in Done" ] && [ "$(added)" = $before ]'
columns Todo Done; later ""
check "without a Backlog it goes to the ready column" '[ "$(bash $B $T/app add "#12")" = "GH-12 is in Todo" ]'
check "another repo's issue and nonsense are refused" '! bash $B $T/app add https://github.com/org/other/issues/12 2>/dev/null && ! bash $B $T/app add x 2>/dev/null && [ "$(added)" = $((before + 1)) ]'

echo "# factory intake"
columns Todo Done
issue 7 Todo org/app "" | jq -s '{items: .}' > "$T/items.json"; echo '{"items":[]}' > "$T/drafts.json"
export SDLC_FACTORY_HOME="$T/factory" SDLC_KIT_HOME="$T/kit" SDLC_GUARD_DIR="$T/guard"
mkdir -p "$SDLC_FACTORY_HOME"; echo on > "$SDLC_FACTORY_HOME/mode"; echo "$T/app" > "$SDLC_FACTORY_HOME/watch"
check "a repo with a board queues from the board" 'bash $PLUGIN/skills/sdlc/factory/run.sh intake | grep -q "queued GH-7" && ! grep -q "issue list" $T/gh.log'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
