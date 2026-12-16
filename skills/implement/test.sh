#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

RELINK="$(cd "$(dirname "$0")" && pwd)/relink-npm-layout.mjs"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
command -v node >/dev/null && command -v npm >/dev/null || { echo "skip: node and npm needed"; exit 0; }

app() {
  rm -rf "$T/app" && mkdir -p "$T/app/node_modules/a/bin" "$T/app/node_modules/b"
  echo '{"name":"app","version":"1.0.0"}' > "$T/app/package.json"
  echo '{"name":"a","version":"1.0.0","bin":{"a":"bin/a.js"}}' > "$T/app/node_modules/a/package.json"
  printf '#!/usr/bin/env node\nconsole.log("a")\n' > "$T/app/node_modules/a/bin/a.js"
  echo '{"name":"b","version":"2.0.0"}' > "$T/app/node_modules/b/package.json"
}
lock() { printf '{"lockfileVersion":3,"packages":{"":{"name":"app"},%s}}' "$1" > "$T/app/package-lock.json"; }

echo "# relink-npm-layout.mjs"
app
lock '"node_modules/a":{"version":"1.0.0","bin":{"a":"bin/a.js"}}'
out=$(node "$RELINK" "$T/app" 2>&1); code=$?
check "relinks the lockfile entries" '[ $code = 0 ] && grep -q "relinked 1 lockfile entries" <<<"$out"'
check "package lands at its npm path" '[ -f $T/app/node_modules/a/package.json ]'
check "bin is linked and executable" '[ -L $T/app/node_modules/.bin/a ] && [ -x $T/app/node_modules/a/bin/a.js ]'
check "no staging or retired dirs left" '[ ! -e $T/app/node_modules.relink ] && [ ! -e $T/app/node_modules.bun ]'

app
lock '"node_modules/a":{"version":"1.0.0"},"node_modules/zz-not-installed-anywhere":{"version":"0.0.0-none","integrity":"sha512-x"}'
out=$(npm_config_offline=true node "$RELINK" "$T/app" 2>&1); code=$?
check "a package bun did not install and npm cannot fetch → exit 1" '[ $code = 1 ] && grep -q "relink aborted" <<<"$out"'
check "the failed run leaves node_modules as it was, no staging" '[ -f $T/app/node_modules/a/package.json ] && [ ! -e $T/app/node_modules.relink ]'

app
lock '"node_modules/l":{"link":true,"resolved":"missing-dir"},"node_modules/l/node_modules/b":{"version":"2.0.0"}'
out=$(node "$RELINK" "$T/app" 2>&1); code=$?
check "a throw mid-build removes the staging dir" '[ $code != 0 ] && grep -q ENOENT <<<"$out" && [ ! -e $T/app/node_modules.relink ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
