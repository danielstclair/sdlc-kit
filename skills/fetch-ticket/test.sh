#!/usr/bin/env bash
set -uo pipefail

S="$(cd "$(dirname "$0")" && pwd)/gh-issue.sh"
fails=0
check() { if [ "$(bash "$S" --parse "$1" 2>/dev/null)" = "$2" ]; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }

check GH-42 "- 42"
check gh-42 "- 42"
check '#42' "- 42"
check 42 "- 42"
check acme/web-app#42 "acme/web-app 42"
check https://github.com/acme/web-app/issues/42 "acme/web-app 42"
check 'https://github.com/acme/web-app/issues/42#issuecomment-1' "acme/web-app 42"
check PROJ-42 ""
check https://github.com/acme/web-app/pull/42 ""

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
