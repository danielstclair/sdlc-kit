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
echo "# a proof stays away from the user's own data"
export ENV T
export H; H=$(bash "$ENV" home)
trap 'rm -rf "$T" "$H"' EXIT
mkdir -p "$T/me" "$T/tools"
printf '#!/bin/sh\ntouch "$T/joined"\n' > "$T/tools/tailscale"; cp "$T/tools/tailscale" "$T/tools/open"; chmod +x "$T/tools/"*
printf '#!/bin/sh\ntailscale up\nopen -a App\necho "$HOME ${XDG_CONFIG_HOME:-unset}" > "$HOME/where"\nexit 7\n' > "$T/app"; chmod +x "$T/app"
HOME="$T/me" XDG_CONFIG_HOME="$T/me/.config" PATH="$T/tools:$PATH" bash "$ENV" run "$H" "$T/app" 2>"$T/err"; code=$?
check "home makes an empty folder" '[ -n "$H" ] && [ -d "$H" ]'
check "the app writes to it, not to the user's home" '[ -z "$(ls -A $T/me)" ] && [ "$(cat $H/where)" = "$(cd $H && pwd -P) unset" ]'
check "its exit code comes through" '[ $code = 7 ]'
check "network tools and app openers do not run, even from inside the app" '[ ! -e $T/joined ] && grep -q "tailscale is blocked" $T/err && grep -q "open is blocked" $T/err'
check "the user's own home is refused" 'HOME=$T/me bash $ENV run $T/me true 2>/dev/null; [ $? = 2 ]'
check "run without a command is refused" 'bash $ENV run $H 2>/dev/null; [ $? = 2 ]'
port=$(bash "$ENV" port)
python3 -m http.server --bind 127.0.0.1 --directory "$H" "$port" >"$T/serve" 2>&1 & server=$!
disown "$server"
for _ in $(seq 50); do curl -s "http://127.0.0.1:$port/where" >/dev/null && break; sleep 0.1; done
check "a local server is still reachable" 'bash $ENV run $H curl -sf http://127.0.0.1:$port/where | grep -q unset'
kill "$server"

echo
echo "# a partial proof is not a pass"
KIT="$(cd "$(dirname "$0")/../.." && pwd)"
export KIT
check "the prover stops after 60 minutes and lists what is unproven" 'grep -qF "At 60 minutes start nothing new" $KIT/agents/prover.md && grep -qF "\"unproven\":[" $KIT/agents/prover.md && grep -qF "partial: <why>" $KIT/agents/prover.md'
check "every reader of the verdict handles it" '[ -z "$(cd $KIT/skills && grep -Li "partial.*unproven\|unproven.*partial" prove-it/SKILL.md implement/SKILL.md implement/modes/unattended.md deliver/SKILL.md sdlc/report.md agent-team/SKILL.md)" ]'
check "an unattended run with one needs the user" 'grep -F "unproven" $KIT/skills/sdlc/report.md | grep -qF "blockers"'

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
