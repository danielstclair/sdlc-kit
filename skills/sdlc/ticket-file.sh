#!/usr/bin/env bash
set -uo pipefail
. "$(dirname "$0")/lib.sh"

usage() { echo "usage: ticket-file.sh <repo dir> new <src.md|-> | show <KEY> | labelled|unlabelled <label> | label <KEY> <label> | status <KEY> <todo|in-progress|in-review|done>" >&2; exit 2; }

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

create_exclusive() { ( set -o noclobber; : > "$1" ) 2>/dev/null; }

fail() { echo "ticket-file.sh: $1" >&2; exit 1; }

claim_ticket() {
  local kit="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}" highest counter number tries=0
  mkdir -p "$dir" || fail "cannot create $dir"
  mkdir -p "$kit/local-claims" || fail "cannot create $kit/local-claims; set SDLC_KIT_HOME to a writable directory"
  [ -w "$dir" ] || fail "$dir is not writable"
  [ -w "$kit/local-claims" ] || fail "$kit/local-claims is not writable; set SDLC_KIT_HOME to a writable directory"
  highest=$(ls "$dir" | sed -nE 's/^LOCAL-([0-9]+)\.md$/\1/p' | sort -n | tail -1)
  counter=$(grep -E '^[0-9]+$' "$kit/local-seq" 2>/dev/null | head -1)
  highest=$((10#${highest:-0}))
  counter=$((10#${counter:-0}))
  number=$(( highest > counter ? highest : counter ))
  while [ "$tries" -lt 1000 ]; do
    number=$((number + 1))
    tries=$((tries + 1))
    create_exclusive "$kit/local-claims/LOCAL-$number" || continue
    create_exclusive "$dir/LOCAL-$number.md" || continue
    key="LOCAL-$number"
    record_counter "$kit" "$number"
    return 0
  done
  fail "no free LOCAL number after $tries tries"
}

record_counter() {
  local kit=$1 number=$2 current
  current=$(grep -E '^[0-9]+$' "$kit/local-seq" 2>/dev/null | head -1)
  [ "$number" -gt $((10#${current:-0})) ] || return 0
  { echo "$number" > "$kit/local-seq.tmp.$$" && mv "$kit/local-seq.tmp.$$" "$kit/local-seq"; } 2>/dev/null || rm -f "$kit/local-seq.tmp.$$"
}

has_frontmatter() { [ "$(head -1 "$1")" = --- ] && sed -n '2,$p' "$1" | grep -qx -- '---'; }

frontmatter_lines() { awk 'NR == 1 { next } /^---$/ { exit } { print }' "$1"; }

body_lines() { awk 'NR == 1 { next } done { print; next } /^---$/ { done = 1 }' "$1"; }

derive_title() {
  local text title
  text=$(cat)
  title=$(grep -m1 -E '^# ' <<<"$text" | sed -E 's/^# +//')
  [ -n "$title" ] || title=$(awk '/^## Goal[[:space:]]*$/ { goal = 1; next } goal && /^#/ { exit } goal && /[^[:space:]]/ { sub(/^[[:space:]]+/, ""); print; exit }' <<<"$text")
  [ -n "$title" ] || title=$(grep -m1 -E '[^[:space:]]' <<<"$text" | sed -E 's/^#+ *//; s/^[[:space:]]+//')
  echo "$title"
}

frontmatter_value() { frontmatter_lines "$1" | grep -m1 -E "^$2:" | sed -E "s/^$2: *//"; }

write_ticket() {
  local src=$1 out=$2
  if has_frontmatter "$src"; then
    {
      echo ---
      frontmatter_lines "$src"
      [ -n "$(frontmatter_value "$src" title)" ] || echo "title: $(body_lines "$src" | derive_title)"
      [ -n "$(frontmatter_value "$src" status)" ] || echo "status: todo"
      echo ---
      body_lines "$src"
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

ticket_labels() {
  frontmatter_lines "$1" | awk '/^labels:/ { sub(/^labels:/, ""); inside = 1; print; next }
    inside && /^[[:space:]]*-[[:space:]]/ { sub(/^[[:space:]]*-/, ""); print; next }
    /^[[:space:]]*(#.*)?$/ { next }
    { inside = 0 }' | tr -d "[]\"'" | tr ',' '\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' | grep .
}

has_label() { ticket_labels "$1" | grep -qxF -- "$2"; }

with_frontmatter() {
  awk -v key="$2:" -v line="$2: $3" 'NR == 1 && $0 == "---" { inside = 1; print; next }
    inside && replaced && /^[[:space:]]*-[[:space:]]/ { held = ""; next }
    inside && replaced && /^[[:space:]]*(#.*)?$/ { held = held $0 "\n"; next }
    { printf "%s", held; held = ""; replaced = 0 }
    inside && $0 == "---" { if (!done) print line; inside = 0; print; next }
    inside && index($0, key) == 1 { print line; done = 1; replaced = 1; next }
    { print }' "$1"
}

set_frontmatter() {
  staged="$dir/.$(basename "$1").tmp.$$"
  trap 'rm -f "$staged" "${scratch:-}"' EXIT
  cp -p "$1" "$staged" || fail "cannot write in $dir"
  with_frontmatter "$2" "$3" "$4" > "$staged" && mv "$staged" "$1"
}

case "$action" in
  new)
    src=${3:-}
    [ -n "$src" ] || usage
    scratch=$(mktemp)
    trap 'rm -f "$scratch"' EXIT
    if [ "$src" = - ]; then tr -d '\r' > "$scratch"; else tr -d '\r' < "$src" > "$scratch" || exit 1; fi
    claim_ticket
    write_ticket "$scratch" "$dir/$key.md"
    echo "$key"
    ;;
  show)
    path=$(existing_ticket "${3:-}") || exit $?
    cat "$path"
    ;;
  labelled|unlabelled)
    [ -n "${3:-}" ] || usage
    for number in $(ls "$dir" 2>/dev/null | sed -nE 's/^LOCAL-([0-9]+)\.md$/\1/p' | sort -n); do
      path="$dir/LOCAL-$number.md"
      has_frontmatter "$path" && [ "$(frontmatter_value "$path" status)" = todo ] || continue
      if has_label "$path" "$3"; then found=labelled; else found=unlabelled; fi
      [ "$found" != "$action" ] || echo "LOCAL-$number"
    done
    exit 0
    ;;
  label)
    [ -n "${4:-}" ] || usage
    path=$(existing_ticket "${3:-}") || exit $?
    has_frontmatter "$path" || fail "$3 has no frontmatter"
    has_label "$path" "$4" && exit 0
    labels=$( (ticket_labels "$path"; echo "$4") | paste -sd, - | sed 's/,/, /g')
    set_frontmatter "$path" "$path" labels "$labels"
    ;;
  status)
    case "${4:-}" in
      todo|in-progress|in-review|done) ;;
      *) echo "ticket-file.sh: bad status '${4:-}', expected todo|in-progress|in-review|done" >&2; exit 2 ;;
    esac
    path=$(existing_ticket "${3:-}") || exit $?
    scratch=$(mktemp)
    normalized=$(mktemp)
    tr -d '\r' < "$path" > "$normalized"
    if has_frontmatter "$normalized"; then cp "$normalized" "$scratch"; else write_ticket "$normalized" "$scratch"; fi
    rm -f "$normalized"
    set_frontmatter "$path" "$scratch" status "$4"
    ;;
  *) usage ;;
esac
