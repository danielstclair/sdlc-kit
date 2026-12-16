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


echo "# adf.jq"
D="$(dirname "$S")"
md=$(jq -r -f "$D/adf.jq" "$D/adf-sample.json")
adf() { if grep -qxF -- "$2" <<<"$md"; then echo "ok    adf: $1"; else echo "FAIL  adf: $1"; fails=$((fails + 1)); fi; }
adf "links keep their URL" "see [docs](https://x.y)"
adf "ordered lists are numbered" "2. two"
adf "nested lists indent" "  - nested"
adf "tables keep rows" "| 1 | 2 |"
adf "tables get a header rule" "|---|---|"
adf "comments are rendered" "use v2"
adf "comment author and date" "**Ann** (2026-12-01):"
adf "issue links are rendered" "- blocks P-2: other"

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
