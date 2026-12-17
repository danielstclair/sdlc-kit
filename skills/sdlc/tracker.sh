#!/usr/bin/env bash
# tracker.sh [--source] [<repo dir>] [<KEY>] — prints the issue tracker for that repo (default: cwd): `linear`, `github`, `sous`, `jira` or `file`.
# With --source it prints `<tracker> <source>`, source being env, ticket, sous, sdlc.json, AGENTS.md, CLAUDE.md, acli or default.
# Order: $SDLC_TRACKER, a KEY that is a Sous task (`sous`, or `jira` when Jira-mirrored), `.tracker` in
# <repo>/.claude/sdlc.json, an `Issue tracker:` line in AGENTS.md or CLAUDE.md, `jira` when `acli jira auth status` succeeds, then `file`.
# A KEY `LOCAL-<n>` with a ticket in the main checkout's .sdlc/tickets is always `file` (source ticket).
set -uo pipefail
. "$(dirname "$0")/lib.sh"

with_source=0
if [ "${1:-}" = --source ]; then
  with_source=1
  shift
fi

emit() {
  if [ "$with_source" = 1 ]; then echo "$1 $2"; else echo "$1"; fi
  exit 0
}

case "${SDLC_TRACKER:-}" in
  jira|linear|github|sous|file) emit "$SDLC_TRACKER" env ;;
esac

dir="${1:-$PWD}"
[[ ${2:-} =~ ^LOCAL-[0-9]+$ && -f "$(main_checkout "$dir")/.sdlc/tickets/$2.md" ]] && emit file ticket
if [ -n "${2:-}" ]; then
  sous_bin=$(command -v sous || ls "$HOME/Applications/Sous.app/Contents/Helpers/sous" /Applications/Sous.app/Contents/Helpers/sous 2>/dev/null | head -1)
  sous_tracker=$([ -n "$sous_bin" ] && "$sous_bin" show "$2" 2>/dev/null | jq -r 'select(.id) | if .jira_key == null then "sous" else "jira" end' 2>/dev/null)
  [ -n "$sous_tracker" ] && emit "$sous_tracker" sous
fi

top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")"
tracker="$(jq -r '.tracker // empty | ascii_downcase' "$top/.claude/sdlc.json" 2>/dev/null)"
case "$tracker" in
  jira|linear|github|sous|file) emit "$tracker" sdlc.json ;;
esac
for config in "$top/AGENTS.md" "$top/CLAUDE.md"; do
  tracker="$(grep -oiE '^[-* ]*issue tracker:[* ]*(linear|jira|github|sous|file)\b' "$config" 2>/dev/null | head -1 | grep -oiE '(linear|jira|github|sous|file)$' | tr '[:upper:]' '[:lower:]')"
  [ -n "$tracker" ] && emit "$tracker" "$(basename "$config")"
done
command -v acli >/dev/null 2>&1 && acli jira auth status >/dev/null 2>&1 && emit jira acli
emit file default
