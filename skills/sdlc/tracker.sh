#!/usr/bin/env bash
# tracker.sh [<repo dir>] [<KEY>] — prints the issue tracker for that repo (default: cwd): `linear`, `github`, `sous` or `jira`.
# Order: $SDLC_TRACKER, a KEY that is a Sous task (`sous`, or `jira` when Jira-mirrored), `.tracker` in
# <repo>/.claude/sdlc.json, an `Issue tracker:` line in AGENTS.md or CLAUDE.md, then `jira`.
set -uo pipefail

case "${SDLC_TRACKER:-}" in
  jira|linear|github|sous) echo "$SDLC_TRACKER"; exit 0 ;;
esac

dir="${1:-$PWD}"
if [ -n "${2:-}" ]; then
  sous_bin=$(command -v sous || ls "$HOME/Applications/Sous.app/Contents/Helpers/sous" /Applications/Sous.app/Contents/Helpers/sous 2>/dev/null | head -1)
  sous_tracker=$([ -n "$sous_bin" ] && "$sous_bin" show "$2" 2>/dev/null | jq -r 'select(.id) | if .jira_key == null then "sous" else "jira" end' 2>/dev/null)
  if [ -n "$sous_tracker" ]; then
    echo "$sous_tracker"
    exit 0
  fi
fi

top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")"
tracker="$(jq -r '.tracker // empty | ascii_downcase' "$top/.claude/sdlc.json" 2>/dev/null)"
case "$tracker" in
  jira|linear|github|sous) echo "$tracker"; exit 0 ;;
esac
for config in "$top/AGENTS.md" "$top/CLAUDE.md"; do
  tracker="$(grep -oiE '^[-* ]*issue tracker:[* ]*(linear|jira|github|sous)\b' "$config" 2>/dev/null | head -1 | grep -oiE '(linear|jira|github|sous)$' | tr '[:upper:]' '[:lower:]')"
  if [ -n "$tracker" ]; then
    echo "$tracker"
    exit 0
  fi
done
echo jira
