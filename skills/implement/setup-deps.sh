#!/usr/bin/env bash
# implement Worktree mode step W3 deps for one lockfile dir, with every fallback inside the script.
# package-lock.json: clone node_modules from main → bun + relink-npm-layout.mjs → npm ci. The .nvmrc node
# goes first on PATH, since npm's `#!/usr/bin/env node` shebang otherwise picks whatever node PATH has.
# Other lockfiles: the ecosystem's frozen install (pnpm, yarn, bun, uv, poetry, bundler, go, cargo);
# none known → skip with an OK line.
#   setup-deps.sh <main checkout pkg dir> <worktree pkg dir>
# Exit 2 = LavaMoat allowScripts policy gap (npm ci fails the same way): report it, don't retry.
# relink exit 3 = a plain `npm rebuild` failed: falls back to npm ci.
set -uo pipefail
main=$1 dir=$2 here="$(cd "$(dirname "$0")" && pwd)"
want=$(cat "$dir/.nvmrc" "$dir/../.nvmrc" 2>/dev/null | head -1 | tr -d 'v \n')
has() { [ -e "$dir/$1" ]; }
clone() { if [ "$(uname)" = Darwin ]; then cp -c "$@"; else cp --reflink=auto "$@"; fi; }

use_nvmrc_node() {
  bin="$(ls -d "$HOME/.nvm/versions/node/v${want}"* 2>/dev/null | sort -V | tail -1)/bin"
  [ -x "$bin/node" ] || { echo "FAIL no node matching .nvmrc '$want' under ~/.nvm/versions/node"; exit 1; }
  export PATH="$bin:$PATH"
}

frozen_install() {
  command -v "$1" >/dev/null || { echo "FAIL $1 not on PATH (needed for $dir)"; exit 1; }
  (cd "$dir" && "$@") || exit 1
  echo "OK deps via $1"
  exit 0
}

if ! has package-lock.json; then
  { has pnpm-lock.yaml || has yarn.lock || has bun.lockb || has bun.lock; } && [ -n "$want" ] && use_nvmrc_node
  has pnpm-lock.yaml && frozen_install pnpm install --frozen-lockfile
  has yarn.lock && has .yarnrc.yml && frozen_install yarn install --immutable
  has yarn.lock && frozen_install yarn install --frozen-lockfile
  { has bun.lockb || has bun.lock; } && frozen_install bun install --frozen-lockfile
  has uv.lock && frozen_install uv sync --frozen
  has poetry.lock && frozen_install poetry install --no-interaction
  has Gemfile.lock && frozen_install bundle install
  has go.mod && frozen_install go mod download
  has Cargo.lock && frozen_install cargo fetch --locked
  echo "OK no lockfile setup-deps knows in $dir; skipped"
  exit 0
fi

[ -n "$want" ] && use_nvmrc_node
bun="${BUN:-$(command -v bun || echo /opt/homebrew/bin/bun)}"
lock="$dir/package-lock.json" via=

if cmp -s "$main/package-lock.json" "$lock" && [ "$main/node_modules" -nt "$main/package-lock.json" ]; then
  rm -rf "$dir/node_modules" && clone -R "$main/node_modules" "$dir/" && via=clone
elif [ -x "$bun" ] && grep -qE '"lockfileVersion": *[23]' "$lock" && "$bun" install --cwd "$dir" --no-save --ignore-scripts; then
  node "$here/relink-npm-layout.mjs" "$dir"; rc=$?
  [ $rc = 2 ] && { echo "FAIL relink exit 2: LavaMoat allowScripts policy gap (npm ci fails the same way)"; exit 2; }
  [ $rc = 0 ] && via=bun
fi
[ -n "$via" ] || { npm --prefix "$dir" ci --prefer-offline --no-audit --no-fund || exit 1; via=npm; }
[ "$via" = npm ] || npm --prefix "$dir" run prepare --if-present || exit 1
echo "OK deps via $via, node $(node -v)"
