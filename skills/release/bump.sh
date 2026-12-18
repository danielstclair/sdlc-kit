#!/usr/bin/env bash
# bump.sh <repo-dir> [major|minor|patch] — cuts a release from changelog fragments and `## Unreleased`.
# Config, in <repo-dir>/.claude/release.json: `version.files` (JSON files with a top-level "version"),
# `version.changelog` (default CHANGELOG.md), `version.fragments` (default changes/: one .md per PR, holding
# `### Added|Changed|Fixed|Removed` headings with bullets under them, so parallel PRs never touch the same lines).
# Level: the argument, else minor when the release has an Added or Removed entry, else patch.
# Writes the new version to every file, adds `## <version> - <today>` with the entries grouped by heading under a
# fresh empty `## Unreleased`, deletes the fragments, and prints VERSION=<version> plus one CHANGED=<path> per path
# to stage. Commits nothing.
# Lines with no heading above them in their own fragment go under Changed.
# Exit: 0 bumped · 2 usage · 3 no version config, changelog or version file · 4 nothing to release · 5 version files disagree or aren't X.Y.Z
set -euo pipefail

usage() { echo "usage: bump.sh <repo-dir> [major|minor|patch]" >&2; exit 2; }
[ $# -ge 1 ] && [ $# -le 2 ] || usage
dir=$1 level=${2:-}
[[ -z $level || $level =~ ^(major|minor|patch)$ ]] || usage

config="$dir/.claude/release.json"
[ -f "$config" ] && jq -e '.version.files | length > 0' "$config" >/dev/null 2>&1 \
  || { echo "bump.sh: no version.files in $config" >&2; exit 3; }
changelog_rel=$(jq -r '.version.changelog // "CHANGELOG.md"' "$config")
fragments_rel=$(jq -r '.version.fragments // "changes"' "$config")
changelog="$dir/$changelog_rel" fragments="$dir/${fragments_rel%/}"
files=()
while IFS= read -r f; do files+=("$f"); done < <(jq -r '.version.files[]' "$config")
[ -f "$changelog" ] || { echo "bump.sh: no changelog at $changelog" >&2; exit 3; }
for f in "${files[@]}"; do [ -f "$dir/$f" ] || { echo "bump.sh: no version file $f" >&2; exit 3; }; done

current=$(jq -r .version "$dir/${files[0]}")
[[ $current =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bump.sh: ${files[0]} version $current is not X.Y.Z" >&2; exit 5; }
for f in "${files[@]}"; do
  [ "$(jq -r .version "$dir/$f")" = "$current" ] || { echo "bump.sh: $f is at $(jq -r .version "$dir/$f"), ${files[0]} at $current" >&2; exit 5; }
done

frags=()
[ -d "$fragments" ] && while IFS= read -r f; do frags+=("$f"); done < <(find "$fragments" -maxdepth 1 -name '*.md' -type f | sort)

unreleased=$(awk '/^## /{ if (on) exit; on = ($0 ~ /^## Unreleased[[:space:]]*$/); next } on' "$changelog")
source_break="@@bump.sh source break@@"
entries=$( { printf '%s\n' "$unreleased"; for f in "${frags[@]+"${frags[@]}"}"; do echo "$source_break"; cat "$f"; echo; done; } | awk -v brk="$source_break" '
  BEGIN { h = "Changed" }
  $0 == brk { h = "Changed"; next }
  /^### / { h = substr($0, 5); sub(/[[:space:]]+$/, "", h); if (!(h in body)) order[++n] = h; next }
  /[^[:space:]]/ { body[h] = body[h] $0 "\n" }
  END {
    split("Added Changed Fixed Removed", known, " ")
    for (i = 1; i <= 4; i++) { k = known[i]; if (body[k] != "") { printf "### %s\n%s\n", k, body[k] }; seen[k] = 1 }
    for (i = 1; i <= n; i++) { k = order[i]; if (!(k in seen) && body[k] != "") printf "### %s\n%s\n", k, body[k] }
  }')
[ -n "$entries" ] || { echo "bump.sh: nothing to release: no fragments in $fragments_rel and nothing under ## Unreleased" >&2; exit 4; }

if [ -z "$level" ]; then
  level="patch"
  grep -qE '^### (Added|Removed)$' <<<"$entries" && level="minor"
fi
IFS=. read -r major minor patch <<<"$current"
case "$level" in
  major) next="$((major + 1)).0.0" ;;
  minor) next="$major.$((minor + 1)).0" ;;
  patch) next="$major.$minor.$((patch + 1))" ;;
esac

rewrite() {
  local tmp; tmp=$(mktemp)
  "${@:2}" > "$tmp" || { rm -f "$tmp"; return 1; }
  cat "$tmp" > "$1"; rm -f "$tmp"
}
for f in "${files[@]}"; do
  rewrite "$dir/$f" jq --indent 2 --arg v "$next" '.version = $v' "$dir/$f"
done
section="## $next - $(date +%Y-%m-%d)"$'\n\n'"$entries"$'\n\n'
rewrite "$changelog" env section="$section" awk '
  BEGIN { section = ENVIRON["section"] }
  !done && /^## Unreleased[[:space:]]*$/ { print; print ""; printf "%s", section; done = 1; skip = 1; next }
  skip && /^## / { skip = 0 }
  !done && /^## / { print "## Unreleased"; print ""; printf "%s", section; done = 1 }
  !skip { print }
  END { if (!done) { print ""; print "## Unreleased"; print ""; printf "%s", section } }' "$changelog"
for f in "${frags[@]+"${frags[@]}"}"; do rm -f "$f"; done

echo "VERSION=$next"
for f in "${files[@]}" "$changelog_rel"; do echo "CHANGED=$f"; done
[ ${#frags[@]} -gt 0 ] && echo "CHANGED=${fragments_rel%/}"
exit 0
