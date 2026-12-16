#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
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
echo "# pr-evidence.sh"
EV="$(cd "$(dirname "$0")" && pwd)/pr-evidence.sh"
git init -q --bare "$T/remote.git"
git -C "$T/wt" remote add origin https://github.com/o/r.git
git -C "$T/wt" config url."$T/remote.git".insteadOf https://github.com/o/r.git
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
tip() { git -C "$T/remote.git" rev-parse "proof-assets/$1"; }
mkdir -p "$T/proof/20261216-120000/shots/base" "$T/proof/20261216-120000/shots/branch"
printf 'a' > "$T/proof/20261216-120000/shots/base/x.png"
printf 'b' > "$T/proof/20261216-120000/shots/branch/x.png"
printf 'v' > "$T/proof/20261216-120000/run.webm"
printf 's' > "$T/proof/20261216-120000/strategy.md"
first=$(bash "$EV" "$T/wt" K-1 "$T/proof/20261216-120000")
check "pushes images and videos under proof/<KEY>/<run>/" '[ "$(git -C $T/remote.git ls-tree -r --name-only proof-assets/K-1 | tr "\n" " ")" = "proof/K-1/20261216-120000/run.webm proof/K-1/20261216-120000/shots/base/x.png proof/K-1/20261216-120000/shots/branch/x.png " ]'
check "prints the URL prefix of the pushed run" '[ "$first" = "https://github.com/o/r/blob/$(tip K-1)/proof/K-1/20261216-120000/" ]'
check "leaves the checkout clean" '[ -z "$(git -C $T/wt status --porcelain)" ]'
mkdir -p "$T/proof/20261217-090000"
printf 'c' > "$T/proof/20261217-090000/y.png"
second=$(bash "$EV" "$T/wt" K-1 "$T/proof/20261217-090000")
check "second run stacks on the first, keeping old links" 'old=${first#*/blob/}; old=${old%%/*}; [ "$(git -C $T/remote.git rev-parse "$(tip K-1)^")" = "$old" ] && git -C $T/remote.git cat-file -e "$(tip K-1):proof/K-1/20261216-120000/run.webm"'
mkdir -p "$T/team/slug/proof"
printf 'd' > "$T/team/slug/proof/z.png"
third=$(bash "$EV" "$T/wt" feat-x "$T/team/slug/proof")
check "untimestamped folder: printed prefix names the files" 'git -C $T/remote.git cat-file -e "$(tip feat-x):${third#*/blob/*/}z.png"'
mkdir -p "$T/empty"
before=$(tip K-1)
out=$(bash "$EV" "$T/wt" K-1 "$T/empty" 2>/dev/null); code=$?
check "no media: prints nothing, exits 0, pushes nothing" '[ $code = 0 ] && [ -z "$out" ] && [ "$(tip K-1)" = "$before" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
