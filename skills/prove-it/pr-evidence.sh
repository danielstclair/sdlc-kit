#!/usr/bin/env bash
# pr-evidence.sh <DIR> <KEY> <evidence-dir> [remote]
# Pushes the evidence dir's images and videos to branch proof-assets/<KEY> on <remote> (default origin),
# under proof/<KEY>/<run>/ with their paths kept, without touching any checkout or index.
# Each push adds a commit on top of the branch, so links in earlier PR comments keep working.
# Prints the commit sha; embed a file as https://github.com/<owner/repo>/blob/<sha>/proof/<KEY>/<run>/<path>?raw=true
set -euo pipefail

dir=${1:?usage: pr-evidence.sh <DIR> <KEY> <evidence-dir> [remote]}
key=${2:?usage: pr-evidence.sh <DIR> <KEY> <evidence-dir> [remote]}
evidence=${3:?usage: pr-evidence.sh <DIR> <KEY> <evidence-dir> [remote]}
remote=${4:-origin}
branch="proof-assets/$key"
run=$(basename "$evidence")
[[ "$run" =~ ^[0-9]{8}-[0-9]{6}$ ]] || run=$(date -u +%Y%m%d-%H%M%S)

files=$(cd "$evidence" && find . -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.gif' -o -iname '*.webm' -o -iname '*.mp4' \) -size -25M | sed 's|^\./||' | sort)
[ -n "$files" ] || { echo "no images or videos in $evidence" >&2; exit 1; }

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
echo "$commit"
