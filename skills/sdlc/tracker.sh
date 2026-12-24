#!/usr/bin/env bash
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

dir="${1:-$PWD}"
[[ ${2:-} =~ ^LOCAL-[0-9]+$ && -f "$(main_checkout "$dir")/.sdlc/tickets/$2.md" ]] && emit file ticket

case "${SDLC_TRACKER:-}" in
  jira|linear|github|sous|file) emit "$SDLC_TRACKER" env ;;
esac

if [ -n "${2:-}" ]; then
  sous_bin=$(command -v sous || ls "$HOME/Applications/Sous.app/Contents/Helpers/sous" /Applications/Sous.app/Contents/Helpers/sous 2>/dev/null | head -1)
  sous_tracker=$([ -n "$sous_bin" ] && "$sous_bin" show "$2" 2>/dev/null | jq -r 'select(.id) | if .jira_key == null then "sous" else "jira" end' 2>/dev/null)
  [ -n "$sous_tracker" ] && emit "$sous_tracker" sous
fi

config_tracker() {
  local f t found=
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    t="$(jq -r '.tracker // empty | ascii_downcase' "$f" 2>/dev/null)"
    case "$t" in jira|linear|github|sous|file) found="$t $(config_source "$f")" ;; esac
  done < <(bash "$(dirname "$0")/config.sh" files "$dir" "$1")
  [ -n "$found" ] || return 0
  read -r t f <<<"$found"
  emit "$t" "$f"
}
config_source() { case "$1" in */.claude/sdlc.json) echo sdlc.json ;; */.sdlc/config.json) echo config.json ;; *) echo user-config ;; esac; }

top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")"
config_tracker --repo
for config in "$top/AGENTS.md" "$top/CLAUDE.md"; do
  tracker="$(grep -oiE '^[-* ]*issue tracker:[* ]*(linear|jira|github|sous|file)\b' "$config" 2>/dev/null | head -1 | grep -oiE '(linear|jira|github|sous|file)$' | tr '[:upper:]' '[:lower:]')"
  [ -n "$tracker" ] && emit "$tracker" "$(basename "$config")"
done
config_tracker --user
command -v acli >/dev/null 2>&1 && acli jira auth status >/dev/null 2>&1 && emit jira acli
emit file default
