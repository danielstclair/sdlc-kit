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
check "nor are more than ten" 'cant "more than 10" $(seq 11)'
check "nor a log without names" ': > "$T/log"; out=$(bash "$RT" sort "$T/app" main "$T/log"); [ $? = 3 ] && grep -q "names no failed" <<<"$out"'
echo '{"commands":{"test":"npm test"}}' > "$T/app/.sdlc/config.json"
check "a repo without a command for one test says what to set" 'cant commands.retest mine'
echo '{"commands":{"test":"pytest"}}' > "$T/app/.sdlc/config.json"; g commit -qam pytest
mkdir "$T/bin"; printf '#!/bin/sh\necho "$1" >> "$T/pytest"\n' > "$T/bin/pytest"; chmod +x "$T/bin/pytest"
check "pytest needs no setting" 'printf "FAILED a.py::b[x y] - z\n" > "$T/log"; [ "$(PATH="$T/bin:$PATH" bash "$RT" sort "$T/app" main "$T/log")" = "$(printf "alone\ta.py::b[x y]")" ] && [ "$(cat "$T/pytest")" = "a.py::b[x y]" ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
