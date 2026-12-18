#!/usr/bin/env bash
# bump.sh <repo-dir> [major|minor|patch] — cuts a release from the changelog's `## Unreleased` section.
# Reads `version.files` (JSON files with a top-level "version") and `version.changelog` (default CHANGELOG.md) from
# <repo-dir>/.claude/release.json. Level: the argument, else minor when Unreleased has an Added or Removed heading, else patch.
# Writes the new version to every file, turns `## Unreleased` into `## <version> - <today>` under a fresh empty
# `## Unreleased`, and prints VERSION=<version>. Commits nothing.
# Exit: 0 bumped · 2 usage · 3 no version config · 4 Unreleased is empty or missing · 5 version files disagree
set -euo pipefail

usage() { echo "usage: bump.sh <repo-dir> [major|minor|patch]" >&2; exit 2; }
[ $# -ge 1 ] && [ $# -le 2 ] || usage
dir=$1 level=${2:-}
[[ -z $level || $level =~ ^(major|minor|patch)$ ]] || usage

config="$dir/.claude/release.json"
[ -f "$config" ] && jq -e '.version.files | length > 0' "$config" >/dev/null 2>&1 \
  || { echo "bump.sh: no version.files in $config" >&2; exit 3; }
changelog="$dir/$(jq -r '.version.changelog // "CHANGELOG.md"' "$config")"
files=()
while IFS= read -r f; do files+=("$dir/$f"); done < <(jq -r '.version.files[]' "$config")

unreleased=$(awk '/^## /{ if (on) exit; on = ($0 ~ /^## Unreleased[[:space:]]*$/); next } on' "$changelog" 2>/dev/null)
grep -q '[^[:space:]]' <<<"$unreleased" || { echo "bump.sh: nothing under ## Unreleased in $changelog" >&2; exit 4; }

current=$(jq -r .version "${files[0]}")
for f in "${files[@]}"; do
  [ "$(jq -r .version "$f")" = "$current" ] || { echo "bump.sh: $f is at $(jq -r .version "$f"), ${files[0]} at $current" >&2; exit 5; }
done

if [ -z "$level" ]; then
  level="patch"
  grep -qE '^### (Added|Removed)' <<<"$unreleased" && level=minor
fi
IFS=. read -r major minor patch <<<"$current"
case "$level" in
  major) next="$((major + 1)).0.0" ;;
  minor) next="$major.$((minor + 1)).0" ;;
  patch) next="$major.$minor.$((patch + 1))" ;;
esac

for f in "${files[@]}"; do
  tmp=$(mktemp)
  jq --indent 2 --arg v "$next" '.version = $v' "$f" > "$tmp" && cat "$tmp" > "$f" && rm -f "$tmp"
done
tmp=$(mktemp)
awk -v heading="## $next - $(date +%Y-%m-%d)" '
  !done && /^## Unreleased[[:space:]]*$/ { print; print ""; print heading; done = 1; next }
  { print }' "$changelog" > "$tmp" && cat "$tmp" > "$changelog" && rm -f "$tmp"
echo "VERSION=$next"
