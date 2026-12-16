#!/usr/bin/env bash
# shellcheck disable=SC2016
set -uo pipefail

ENV="$(cd "$(dirname "$0")" && pwd)/prove-env.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

git -C "$T" init -q -b main
git -C "$T" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$T" worktree add -q -b wt "$T/wt"

echo "# prove-env.sh"
check "port prints a number" '[[ "$(bash $ENV port)" =~ ^[0-9]+$ ]]'
check "scratch creates .prove-it and prints it" '[ "$(bash $ENV scratch $T/wt)" = "$T/wt/.prove-it" ] && [ -d $T/wt/.prove-it ]'
touch "$T/wt/.prove-it/spec.ts"
check "scratch files stay out of git status" '[ -z "$(git -C $T/wt status --porcelain)" ]'
bash "$ENV" scratch "$T/wt" >/dev/null
check "exclude line written once" '[ "$(grep -cxF .prove-it/ "$(git -C $T rev-parse --path-format=absolute --git-path info/exclude)")" = 1 ]'
check "bad args exit 2" 'bash $ENV nope 2>/dev/null; [ $? = 2 ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
