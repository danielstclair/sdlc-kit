#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

FR="$(cd "$(dirname "$0")" && pwd)/full-run.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
export FR T SDLC_KIT_HOME="$T/kit"
unset SDLC_FULL_RUN SDLC_FULL_RUN_WAIT SDLC_TEST_PORT
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'touch "$T/go"; kill $(cat "$T/server" 2>/dev/null) 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/a" "$T/b"
run() { bash "$FR" run "$@"; }
until_there() { for _ in $(seq 100); do [ ! -e "$1" ] || return 0; sleep 0.1; done; return 1; }
hold() { rm -f "$T/go" "$T/held"; bash "$FR" run "$T/a" 'touch "$T/held"; while [ ! -e "$T/go" ]; do sleep 0.1; done' & holder=$!; until_there "$T/held"; }

echo "# one at a time"
check "it runs in the folder and exits as the command does" '[ "$(run "$T/a" pwd)" = "$T/a" ] && { run "$T/a" "exit 7"; [ $? = 7 ]; }'
for n in 1 2 3 4; do run "$T/a" 'echo in >> "$T/order"; sleep 0.3; echo out >> "$T/order"' 2>/dev/null & done; wait
check "four at once run one after another" '[ "$(paste -sd" " - < $T/order)" = "in out in out in out in out" ]'
hold
out=$(SDLC_FULL_RUN_WAIT=1 run "$T/b" 'touch "$T/stolen"' 2>/dev/null); code=$?
check "a live one is never pushed aside: the wait ends and says who has it" '[ $code = 75 ] && [ ! -e $T/stolen ] && grep -q "still going.*$T/a (pid $holder" <<<"$out"'
check "a run inside the run that has the turn goes ahead" 'SDLC_FULL_RUN=$SDLC_KIT_HOME/full-run.lock SDLC_FULL_RUN_WAIT=1 run "$T/b" true'
check "one inside a run of another home does not" 'SDLC_FULL_RUN=/elsewhere SDLC_FULL_RUN_WAIT=1 run "$T/b" true >/dev/null 2>&1; [ $? = 75 ]'
touch "$T/go"; wait "$holder"
check "and it is free afterwards" 'SDLC_FULL_RUN_WAIT=0 run "$T/b" true'

echo "# a holder that died"
hold
( sleep 1; kill -9 "$holder" ) &
check "a killed one frees the turn for the one that waits" 'SDLC_FULL_RUN_WAIT=20 run "$T/b" true 2>/dev/null'
touch "$T/go"; wait 2>/dev/null
check "a note left by a dead one, even with a living pid in it, holds nobody up" 'echo "$T/a (pid $$, since 01:00)" > $SDLC_KIT_HOME/full-run.lock; SDLC_FULL_RUN_WAIT=0 run "$T/b" true'
run "$T/a" 'sleep 60 >/dev/null 2>&1 & echo $! > "$T/server"'
check "neither does a server the tests left running" 'kill -0 "$(cat $T/server)" && SDLC_FULL_RUN_WAIT=0 run "$T/b" true'

echo "# ports"
port() { bash "$FR" port "$1"; }
check "each checkout has its own, the same every time" 'a=$(port "$T/a") b=$(port "$T/b"); [ "$a" != "$b" ] && [ "$(port "$T/a")" = "$a" ]'
check "the command reads it from the environment" '[ "$(run "$T/b" "echo \$SDLC_TEST_PORT")" = "$(port "$T/b")" ]'
git init -q "$T/repo"; mkdir "$T/repo/ui"
check "a folder inside a checkout shares its port" '[ "$(port "$T/repo/ui")" = "$(port "$T/repo")" ]'
for n in $(seq 12); do mkdir "$T/w$n"; port "$T/w$n" > "$T/w$n/port" & done; wait
check "asked for at once, they still differ, 20 apart" '[ "$(cat "$T"/w*/port | sort -u | wc -l | tr -d " ")" = 12 ] && ! cat "$T"/w*/port | awk "\$1 % 20" | grep -q .'
gone=$(port "$T/w3"); rm -r "$T/w3"; mkdir "$T/new"
check "a removed checkout gives its ports back" '[ "$(port "$T/new")" = "$gone" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
