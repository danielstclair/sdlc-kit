#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

RT="$(cd "$(dirname "$0")" && pwd)/retest.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
export RT T SDLC_KIT_HOME="$T/kit" SDLC_CONFIG_HOME="$T/userconfig"
unset SDLC_FULL_RUN SDLC_TEST_PORT
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

echo "# the failed tests of a log"
names() { bash "$RT" failed | paste -sd'|' -; }
check "Playwright, without line numbers, which differ between branches" '[ "$(printf "[3/9] [webkit] › e2e/a.spec.ts:4:1 › a failed load\n  1) [webkit] › e2e/s.spec.ts:87:1 › Sessions › drag ─────\n    Error: x\n" | names)" = "e2e/s.spec.ts › Sessions › drag" ]'
check "Vitest and Jest" '[ "$(printf " FAIL  src/a.test.ts > saves > twice\nFAIL src/b.test.js (5.2 s)\n" | names)" = "src/a.test.ts > saves > twice|src/b.test.js" ]'
check "pytest" '[ "$(printf "FAILED tests/test_a.py::test_b[x y] - assert 1 == 2\n" | names)" = "tests/test_a.py::test_b[x y]" ]'
check "cargo and nextest, once each" '[ "$(printf "test a::failed_b ... ok\ntest a::b ... FAILED\ntest result: FAILED. 0 passed\n        FAIL [   0.008s] (19/36) core::it x::y\n    test x::y ... FAILED\n        FAIL [   0.008s] (19/36) core::it x::y\n" | names)" = "a::b|core::it x::y" ]'
check "go, without its packages" '[ "$(printf -- "--- FAIL: TestA (0.01s)\nFAIL\nFAIL\tex.com/a\t0.2s\n" | names)" = TestA ]'
check "colors do not hide one" '[ "$(printf "\033[31m FAIL \033[0m src/a.test.ts\n" | names)" = "src/a.test.ts" ]'

echo "# sorting"
g() { git -C "$T/app" -c user.name=t -c user.email=t@t "$@"; }
git init -q --bare -b main "$T/remote.git"; git clone -q "$T/remote.git" "$T/app" 2>/dev/null
g checkout -q -b main; mkdir "$T/app/t" "$T/app/.sdlc"
cat > "$T/app/one.sh" <<'STUB'
#!/bin/sh
[ -e "t/$1" ] || { echo "no test $1"; exit 1; }
sh "t/$1" || { echo "FAIL $1"; exit 1; }
STUB
echo '{"commands":{"test":"npm test","retest":"sh one.sh"}}' > "$T/app/.sdlc/config.json"
echo true > "$T/app/t/chance"; echo false > "$T/app/t/old"; echo true > "$T/app/t/mine"
g add -A; g commit -qm init; g push -q origin main
g checkout -q -b work; echo false > "$T/app/t/mine"; echo false > "$T/app/t/new"; g add -A; g commit -qm work
sorted() { printf 'FAIL %s\n' "$@" > "$T/log"; bash "$RT" sort "$T/app" main "$T/log"; }
check "passes alone, fails on both, or on the branch only, a test the base lacks included" '[ "$(sorted chance old mine new | tr "\t\n" " |")" = "alone chance|both old|branch mine|branch new|" ]'
check "the checkout is back on its branch and clean" '[ "$(g symbolic-ref --short HEAD)" = work ] && [ -z "$(g status --porcelain)" ]'
cant() { out=$(sorted "${@:2}"); [ $? = 3 ] && grep -q "$1" <<<"$out"; }
check "a test that cannot be run alone is not sorted" 'cant "does not work" gone'
on_base() { g checkout -q main; g reset -q --hard origin/main; "$@"; g add -A; g commit -qm base; g push -q origin main; g checkout -q work; }
broken_runner() { sed -i.bak 's/^sh "t/nosuchrunner; exit 1; sh "t/' "$T/app/one.sh"; rm "$T/app/one.sh.bak"; }
deps_ref() { g rev-parse -q --verify refs/sdlc-deps/work; }
cp "$T/app/one.sh" "$T/one.sh"
on_base broken_runner
check "a test the base has, but cannot run there, is not the branch's fault" 'cant "\"mine\" on main does not work" mine'
check "one the base lacks still is" '[ "$(sorted new)" = "$(printf "branch\tnew")" ]'
on_base cp "$T/one.sh" "$T/app/one.sh"
gone_runner() { git -C "$T/app" rm -q one.sh; }
echo '{"commands":{"test":"npm test","retest":"./one.sh"}}' > "$T/app/.sdlc/config.json"; chmod +x "$T/app/one.sh"; g commit -qam runner
on_base gone_runner
check "nor is one whose command the base lacks altogether" 'cant "on main does not work" new'
chmod_runner() { cp "$T/one.sh" "$T/app/one.sh"; chmod +x "$T/app/one.sh"; }
on_base chmod_runner
g checkout -q -b titles
printf 'test("drag", x)\n' > "$T/app/t/ui.spec.ts"; g add -A; g commit -qm ui; g push -qf origin titles:main; printf 'test("drag", x); test("drop", x)\n' > "$T/app/t/ui.spec.ts"
printf '#!/bin/sh\n[ -n "$(git symbolic-ref -q HEAD)" ] || { echo "no tests found"; exit 1; }\nn=${1#* › }; printf "  1) [webkit] › ui.spec.ts:1:1 › $n ──\n"; exit 1\n' > "$T/ui.sh"
echo '{"commands":{"test":"npm test","retest":"sh $T/ui.sh"}}' > "$T/app/.sdlc/config.json"; g commit -qam drop
ui() { printf '  1) [webkit] › ui.spec.ts:1:1 › %s ──\n' "$1" > "$T/log"; bash "$RT" sort "$T/app" main "$T/log"; }
check "a new test in a file the base has is the branch's" '[ "$(ui drop)" = "$(printf "branch\tui.spec.ts › drop")" ]'
check "one the base's file has too cannot be told" 'out=$(ui drag); [ $? = 3 ]'
g checkout -q work

echo "# dependencies"
mkdir "$T/bin"; printf '#!/bin/sh\n[ ! -e "$T/no-install" ] || ! grep -q work go.mod || exit 1\ncat go.mod > "$T/installed"\n' > "$T/bin/go"; chmod +x "$T/bin/go"
base_mod() { echo 'module app' > "$T/app/go.mod"; }
on_base base_mod; echo 'module work' > "$T/app/go.mod"; g add -A; g commit -qm mod
with_go() { PATH="$T/bin:$PATH" sorted "$@"; }
check "the branch's come back with it, and nothing is left to do" 'with_go mine >/dev/null && [ "$(cat $T/installed)" = "module work" ] && ! deps_ref >/dev/null'
hook="$T/app/.git/hooks/post-checkout"; mkdir -p "$(dirname "$hook")"; printf '#!/bin/sh\nsleep 60 >/dev/null 2>&1 &\necho $! >> "$T/left"\n' > "$hook"; chmod +x "$hook"
with_go mine >/dev/null; rm "$hook"
check "what switching to the base leaves running does not keep the turn" 'kill -0 $(cat "$T/left") && SDLC_FULL_RUN_WAIT=0 bash "$(dirname "$RT")/full-run.sh" run "$T" true 2>/dev/null'
xargs kill < "$T/left" 2>/dev/null
touch "$T/no-install"
check "when they do not, it cannot tell, and the next run knows whose are installed" 'out=$(with_go mine); [ $? = 3 ] && [ "$(g symbolic-ref --short HEAD)" = work ] && [ "$(deps_ref)" = "$(g rev-parse origin/main)" ]'
rm "$T/no-install"; g update-ref -d refs/sdlc-deps/work

echo "# limits"
check "nor are more than ten" 'cant "more than 10" $(seq 11)'
check "nor a log without names" ': > "$T/log"; out=$(bash "$RT" sort "$T/app" main "$T/log"); [ $? = 3 ] && grep -q "names no failed" <<<"$out"'
echo '{"commands":{"test":"npm test"}}' > "$T/app/.sdlc/config.json"
check "a repo without a command for one test says what to set" 'cant commands.retest mine'
echo '{"commands":{"test":"pytest"}}' > "$T/app/.sdlc/config.json"; g commit -qam pytest
printf '#!/bin/sh\necho "$1" >> "$T/pytest"\n' > "$T/bin/pytest"; chmod +x "$T/bin/pytest"
check "pytest needs no setting" 'printf "FAILED a.py::b[x y] - z\n" > "$T/log"; [ "$(PATH="$T/bin:$PATH" bash "$RT" sort "$T/app" main "$T/log")" = "$(printf "alone\ta.py::b[x y]")" ] && [ "$(cat "$T/pytest")" = "a.py::b[x y]" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
