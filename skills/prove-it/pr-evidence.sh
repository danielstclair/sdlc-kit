#!/usr/bin/env bash
# pr-evidence.sh <DIR> <KEY or slug> <evidence-dir> [remote]
# Pushes the evidence dir's images and videos to branch proof-assets/<KEY> on <remote> (default origin),
# under proof/<KEY>/<run>/ with their paths kept, without touching any checkout or index.
# Each push adds a commit on top of the branch, so links in earlier PR comments keep working.
# Prints the URL prefix of the pushed run, https://github.com/<owner/repo>/blob/<sha>/proof/<KEY>/<run>/,
# with <owner/repo> taken from the remote pushed to; embed a file as <prefix><path>?raw=true.
# No images or videos → prints nothing, pushes nothing, exits 0.
set -euo pipefail

dir=${1:?usage: pr-evidence.sh <DIR> <KEY or slug> <evidence-dir> [remote]}
key=${2:?usage: pr-evidence.sh <DIR> <KEY or slug> <evidence-dir> [remote]}
evidence=${3:?usage: pr-evidence.sh <DIR> <KEY or slug> <evidence-dir> [remote]}
remote=${4:-origin}
branch="proof-assets/$key"
run=$(basename "$evidence")
[[ "$run" =~ ^[0-9]{8}-[0-9]{6}$ ]] || run=$(date -u +%Y%m%d-%H%M%S)

url=$(git -C "$dir" config --get "remote.$remote.url")
[[ "$url" =~ github\.com[:/]([^/]+/[^/]+)$ ]] || { echo "remote $remote is not on GitHub: $url" >&2; exit 1; }
repo=${BASH_REMATCH[1]%.git}

files=$(cd "$evidence" && find . -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' -o -iname '*.webm' -o -iname '*.mp4' \) -size -25M | sed 's|^\./||' | sort)
[ -n "$files" ] || exit 0

index=$(mktemp)
trap 'rm -f "$index"' EXIT
export GIT_INDEX_FILE=$index
rm -f "$index"

parent=()
if git -C "$dir" fetch -q "$remote" "refs/heads/$branch" 2>/dev/null; then
  tip=$(git -C "$dir" rev-parse FETCH_HEAD)
  git -C "$dir" read-tree "$tip"
  parent=(-p "$tip")
fi

while IFS= read -r f; do
  blob=$(git -C "$dir" hash-object -w -- "$evidence/$f")
  git -C "$dir" update-index --add --cacheinfo "100644,$blob,proof/$key/$run/$f"
done <<< "$files"

tree=$(git -C "$dir" write-tree)
commit=$(git -C "$dir" commit-tree "$tree" ${parent[@]+"${parent[@]}"} -m "prove-it evidence for $key ($run). Not for merge.")
git -C "$dir" push -q "$remote" "$commit:refs/heads/$branch"
echo "https://github.com/$repo/blob/$commit/proof/$key/$run/"
