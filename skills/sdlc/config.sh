#!/usr/bin/env bash
# sdlc-kit config, merged from up to three files (later wins, objects merge deeply):
#   user  ${SDLC_CONFIG_HOME:-${XDG_CONFIG_HOME:-~/.config}/sdlc-kit}/config.json
#   repo  <repo>/.claude/sdlc.json            (legacy location, still read)
#   repo  <repo>/.sdlc/config.json            (the main checkout's when the worktree has none)
#
#   config.sh <dir> [--repo|--user] [<jq filter>]   → merged JSON, or the filter's value (strings raw, objects compact, null → nothing)
#   config.sh files <dir> [--repo|--user]          → the files that exist, lowest precedence first
# A file that is not valid JSON is skipped with a note on stderr; preflight.sh fails on it.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

user_file() { echo "${SDLC_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/sdlc-kit}/config.json"; }

repo_files() {
  local top main
  top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null || echo "$1")
  [ -f "$top/.claude/sdlc.json" ] && echo "$top/.claude/sdlc.json"
  if [ -f "$top/.sdlc/config.json" ]; then
    echo "$top/.sdlc/config.json"
  else
    main=$(main_checkout "$top")
    [ -f "$main/.sdlc/config.json" ] && echo "$main/.sdlc/config.json"
  fi
}

files() {
  local dir=$1 scope=${2:-}
  [ "$scope" != --repo ] && [ -f "$(user_file)" ] && user_file
  [ "$scope" != --user ] && repo_files "$dir"
  return 0
}

if [ "${1:-}" = files ]; then
  files "${2:-$PWD}" "${3:-}"
  exit 0
fi

dir=${1:-$PWD}
shift || true
scope=
case "${1:-}" in --repo|--user) scope=$1; shift ;; esac
filter=${1:-.}

merged='{}'
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    echo "config.sh: skipping $f (not a JSON object)" >&2
    continue
  fi
  merged=$(jq -c --slurpfile next "$f" '. * $next[0]' <<<"$merged")
done < <(files "$dir" "$scope")

jq -r "($filter) | if . == null then empty elif type == \"object\" or type == \"array\" then tojson else tostring end" <<<"$merged"
