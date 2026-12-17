#!/usr/bin/env bash
set -uo pipefail
. "$(dirname "$0")/lib.sh"

usage() { echo "usage: ticket-file.sh <repo dir> new <src.md|-> | show <KEY> | status <KEY> <todo|in-progress|in-review|done>" >&2; exit 2; }

[ $# -ge 2 ] || usage
repo=$(main_checkout "$1")
action=$2
dir="$repo/.sdlc/tickets"

ticket_path() {
  [[ ${1:-} =~ ^LOCAL-[0-9]+$ ]] || { echo "ticket-file.sh: bad key '${1:-}', expected LOCAL-<n>" >&2; exit 2; }
  echo "$dir/$1.md"
}

existing_ticket() {
  local path
  path=$(ticket_path "${1:-}") || exit $?
  [ -f "$path" ] || { echo "ticket-file.sh: no ticket $1 in $dir" >&2; exit 1; }
  echo "$path"
}

claim_number() {
  local seq_file="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/local-seq" lock tries=0 highest counter number
  lock="$seq_file.lock"
  mkdir -p "$(dirname "$seq_file")"
  until mkdir "$lock" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -lt 100 ] || rmdir "$lock" 2>/dev/null
    sleep 0.05
  done
  highest=$(ls "$dir" 2>/dev/null | sed -nE 's/^LOCAL-([0-9]+)\.md$/\1/p' | sort -n | tail -1)
  counter=$(grep -E '^[0-9]+$' "$seq_file" 2>/dev/null | head -1)
  number=$(( $(( ${highest:-0} > ${counter:-0} ? ${highest:-0} : ${counter:-0} )) + 1 ))
  echo "$number" > "$seq_file.tmp.$$" && mv "$seq_file.tmp.$$" "$seq_file"
  rmdir "$lock"
  echo "$number"
}

has_frontmatter() { [ "$(head -1 "$1")" = --- ] && sed -n '2,$p' "$1" | grep -qx -- '---'; }

derive_title() {
  local text title
  text=$(cat)
  title=$(grep -m1 -E '^# ' <<<"$text" | sed -E 's/^# +//')
  [ -n "$title" ] || title=$(awk '/^## Goal[[:space:]]*$/ { goal = 1; next } goal && /^#/ { exit } goal && /[^[:space:]]/ { sub(/^[[:space:]]+/, ""); print; exit }' <<<"$text")
  [ -n "$title" ] || title=$(grep -m1 -E '[^[:space:]]' <<<"$text" | sed -E 's/^#+ *//; s/^[[:space:]]+//')
  echo "$title"
}

frontmatter_value() { sed -n '2,/^---$/p' "$1" | grep -m1 -E "^$2:" | sed -E "s/^$2: *//"; }

write_ticket() {
  local src=$1 out=$2
  if has_frontmatter "$src"; then
    {
      echo ---
      sed -n '2,/^---$/p' "$src" | sed '$d'
      [ -n "$(frontmatter_value "$src" title)" ] || echo "title: $(sed '1,/^---$/d' "$src" | derive_title)"
      [ -n "$(frontmatter_value "$src" status)" ] || echo "status: todo"
      echo ---
      sed '1,/^---$/d' "$src"
    } > "$out"
  else
    {
      echo ---
      echo "title: $(derive_title < "$src")"
      echo "status: todo"
      echo ---
      echo
      cat "$src"
    } > "$out"
  fi
}

case "$action" in
  new)
    src=${3:-}
    [ -n "$src" ] || usage
    scratch=$(mktemp)
    trap 'rm -f "$scratch"' EXIT
    if [ "$src" = - ]; then cat > "$scratch"; else cat "$src" > "$scratch" || exit 1; fi
    mkdir -p "$dir"
    key="LOCAL-$(claim_number)"
    write_ticket "$scratch" "$dir/$key.md"
    echo "$key"
    ;;
  show)
    path=$(existing_ticket "${3:-}") || exit $?
    cat "$path"
    ;;
  status)
    case "${4:-}" in
      todo|in-progress|in-review|done) ;;
      *) echo "ticket-file.sh: bad status '${4:-}', expected todo|in-progress|in-review|done" >&2; exit 2 ;;
    esac
    path=$(existing_ticket "${3:-}") || exit $?
    scratch=$(mktemp)
    trap 'rm -f "$scratch"' EXIT
    awk -v status="$4" 'NR == 1 && $0 == "---" { inside = 1; print; next }
      inside && $0 == "---" { if (!done) print "status: " status; inside = 0; print; next }
      inside && /^status:/ { print "status: " status; done = 1; next }
      { print }' "$path" > "$scratch"
    cat "$scratch" > "$path"
    ;;
  *) usage ;;
esac
