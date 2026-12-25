#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

LC="$(cd "$(dirname "$0")" && pwd)/local-checks.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
export LC T SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT
g() { git -C "$T/app" -c user.name=t -c user.email=t@t "$@"; }
commands() { mkdir -p "$T/app/.sdlc"; echo "{\"commands\":$1}" > "$T/app/.sdlc/config.json"; }
status() { bash "$LC" status "$(g rev-parse HEAD)" "$(g rev-parse "${1:-origin/main}")"; }
run() { bash "$LC" run "$T/app" main; }

git init -q --bare -b main "$T/remotes/Org/app.git"
git clone -q "$T/remotes/Org/app.git" "$T/app" 2>/dev/null
g checkout -q -b main; echo a > "$T/app/a"; g add a; g commit -qm init; g push -q origin main
g checkout -q -b work; echo b > "$T/app/b"; g add b; g commit -qm work

check "a commit nobody checked is not a pass" 'out=$(status); [ $? = 1 ] && grep -q "not run on" <<<"$out"'
commands '{"test":"test -f b","lint":"true"}'
check "every command passes: recorded for the commit" 'run >/dev/null && [ "$(status)" = pass ]'
check "a new commit is not covered" 'g commit -q --allow-empty -m next; grep -q "not run on" <<<"$(status)"'
commands '{"test":"echo broken; exit 3","lint":"true"}'
check "a failing command fails the commit and keeps its output" 'out=$(run); [ $? = 1 ] && grep -q "test: FAIL (3)" <<<"$out" && grep -qx "failed: test" <<<"$(status)" && grep -q broken "$(sed -n "s/^log: //p" <<<"$out")"'
commands '{"test":"true","lint":"false"}'
check "a failing lint fails it too" '! run >/dev/null && grep -qx "failed: lint" <<<"$(status)"'
commands '{"lint":"true"}'
check "no test command is not a pass" '! run >/dev/null && grep -q "no test command" <<<"$(status)"'
commands '{"test":"echo changed > a"}'
check "a check that rewrites committed files fails" '! run >/dev/null && grep -q "clean checkout" <<<"$(status)"'
g checkout -q a
commands '{"test":"echo x > left-behind"}'
check "one that leaves files behind fails and names them" 'out=$(run); [ $? = 1 ] && grep -q left-behind <<<"$out"'
rm "$T/app/left-behind"
commands '{"test":"true"}'
echo c > "$T/app/forgotten"
check "uncommitted files are refused by name" 'out=$(run 2>&1); [ $? = 2 ] && grep -q forgotten <<<"$out"'
rm "$T/app/forgotten"; touch "$T/app/.DS_Store"
check "an untracked .DS_Store is not one of them" 'run >/dev/null && [ "$(status)" = pass ]'
rm "$T/app/.DS_Store"
g checkout -q main; g commit -q --allow-empty -m moved; g push -q origin main; g checkout -q work
check "a newer base needs a new run" 'grep -q "before the latest commit on the base" <<<"$(status)"'
bash "$(dirname "$LC")/full-run.sh" run "$T/app" 'touch "$T/held"; while [ ! -e "$T/go" ]; do sleep 0.1; done' &
for _ in $(seq 100); do [ ! -e "$T/held" ] || break; sleep 0.1; done
check "while another full run has the machine nothing runs or is recorded" 'out=$(SDLC_FULL_RUN_WAIT=0 run 2>/dev/null); [ $? = 75 ] && grep -q "another full test run" <<<"$out" && grep -q "before the latest commit" <<<"$(status)"'
touch "$T/go"; wait
check "one with the base merged in passes again" 'g merge -q --no-edit origin/main >/dev/null; run >/dev/null && [ "$(status)" = pass ]'

commands '{"test":"sleep 60 >/dev/null 2>&1 & echo $! > \"$T/left\""}'
run >/dev/null
check "a server the tests leave running does not keep the turn" 'kill -0 $(cat "$T/left") && SDLC_FULL_RUN_WAIT=0 bash "$(dirname "$LC")/full-run.sh" run "$T/app" true 2>/dev/null'
kill "$(cat "$T/left")"

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
