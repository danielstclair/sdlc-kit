#!/usr/bin/env bash
cd "${1:-$PWD}" || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
script="$PWD/bin/rotate.sh"
fresh() { rm -rf "$tmp/d"; mkdir "$tmp/d"; touch "$tmp"/d/backup-{1,2,3,4,5}; }

fresh
out="$("$script" --dry-run "$tmp/d" 2 2>/dev/null)" || exit 1
want="would delete $tmp/d/backup-1
would delete $tmp/d/backup-2
would delete $tmp/d/backup-3"
[ "$out" = "$want" ] || exit 1
[ "$(ls "$tmp/d" | wc -l | tr -d ' ')" = 5 ] || exit 1

fresh
"$script" "$tmp/d" 2 || exit 1
[ "$(ls "$tmp/d" | tr '\n' ' ')" = "backup-4 backup-5 " ] || exit 1

fresh
"$script" "$tmp/d" abc >/dev/null 2>"$tmp/err"
[ $? -eq 2 ] || exit 1
[ -s "$tmp/err" ] || exit 1
[ "$(ls "$tmp/d" | wc -l | tr -d ' ')" = 5 ] || exit 1

out="$("$script" --dry-run "$tmp/d" 10 2>/dev/null)" || exit 1
[ -z "$out" ] || exit 1
