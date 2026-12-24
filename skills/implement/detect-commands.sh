#!/usr/bin/env bash
# Resolve a checkout's test, lint, typecheck and build commands in one call; see test-command.md.
#   detect-commands.sh <dir>
# Prints one JSON object:
#   {"test":{"cmd":"pnpm run test","source":"manifest:package.json"}, "lint":…, "typecheck":…, "build":…,
#    "hints":{"docs":["AGENTS.md:12: pnpm test"], "ci":[".github/workflows/ci.yml:30: pnpm test"]}}
# A key is null when nothing resolves it. `commands.<key>` in the sdlc config (config.sh) wins and has source "config".
# hints are the command-looking lines of the agent docs and CI files, given only when some key did not come from config.
set -uo pipefail

dir=${1:-$PWD}
here=$(cd "$(dirname "$0")" && pwd)
config_sh="$here/../sdlc/config.sh"
keys=(test lint typecheck build)
max_hints=15

cmd_of() { local v="cmd_$1"; echo "${!v:-}"; }
source_of() { local v="source_$1"; echo "${!v:-}"; }
set_cmd() { [ -z "$(cmd_of "$1")" ] && [ -n "$2" ] && { printf -v "cmd_$1" %s "$2"; printf -v "source_$1" %s "$3"; }; return 0; }
has() { [ -e "$dir/$1" ]; }
make_target() { grep -qE "^([A-Za-z0-9_.-]+ +)*$2( +[^ :=?+!][^:]*)?::?([^=:]|$)" "$dir/$1" 2>/dev/null; }

node_manifest() {
  local pm=npm run s
  has pnpm-lock.yaml && pm=pnpm
  has yarn.lock && pm=yarn
  { has bun.lockb || has bun.lock; } && pm=bun
  run="$pm run"
  script() { jq -r --arg s "$1" '.scripts[$s] // empty | select(length > 0) | $s' "$dir/package.json" 2>/dev/null; }
  s=$(script test) && [ -n "$s" ] && set_cmd test "$run test" manifest:package.json
  s=$(script lint) && [ -n "$s" ] && set_cmd lint "$run lint" manifest:package.json
  for s in typecheck type-check check-types tsc; do
    [ -n "$(script "$s")" ] && set_cmd typecheck "$run $s" manifest:package.json
  done
  s=$(script build) && [ -n "$s" ] && set_cmd build "$run build" manifest:package.json
}

task_runner() {
  local file=$1 tool=$2 k
  for k in test lint build; do
    make_target "$file" "$k" && set_cmd "$k" "$tool $k" "manifest:$file"
  done
  make_target "$file" typecheck && set_cmd typecheck "$tool typecheck" "manifest:$file"
  make_target "$file" check && set_cmd lint "$tool check" "manifest:$file"
}

python_manifest() {
  local run=
  has uv.lock && run="uv run "
  has poetry.lock && run="poetry run "
  if has tox.ini; then set_cmd test tox manifest:tox.ini
  elif has noxfile.py; then set_cmd test nox manifest:noxfile.py
  else set_cmd test "${run}pytest" manifest:pyproject.toml
  fi
  grep -q '^\[tool\.ruff' "$dir/pyproject.toml" 2>/dev/null && set_cmd lint "${run}ruff check ." manifest:pyproject.toml
  grep -q '^\[tool\.mypy' "$dir/pyproject.toml" 2>/dev/null && set_cmd typecheck "${run}mypy ." manifest:pyproject.toml
  grep -q '^\[tool\.pyright' "$dir/pyproject.toml" 2>/dev/null && set_cmd typecheck "${run}pyright" manifest:pyproject.toml
  return 0
}

manifests() {
  has package.json && node_manifest
  has Makefile && task_runner Makefile make
  has justfile && task_runner justfile just
  { has pyproject.toml || has tox.ini || has noxfile.py; } && python_manifest
  if has Cargo.toml; then
    set_cmd test "cargo test" manifest:Cargo.toml; set_cmd lint "cargo clippy" manifest:Cargo.toml; set_cmd build "cargo build" manifest:Cargo.toml
  fi
  if has go.mod; then
    set_cmd test "go test ./..." manifest:go.mod; set_cmd lint "go vet ./..." manifest:go.mod; set_cmd build "go build ./..." manifest:go.mod
  fi
  if has build.gradle || has build.gradle.kts; then
    set_cmd test "./gradlew test" manifest:gradle; set_cmd build "./gradlew build" manifest:gradle
  fi
  if has pom.xml; then
    local mvn=mvn; has mvnw && mvn=./mvnw
    set_cmd test "$mvn test" manifest:pom.xml; set_cmd build "$mvn package" manifest:pom.xml
  fi
  if compgen -G "$dir/*.sln" >/dev/null || compgen -G "$dir/*.csproj" >/dev/null; then
    set_cmd test "dotnet test" manifest:dotnet; set_cmd build "dotnet build" manifest:dotnet
  fi
  if has Gemfile; then
    if has spec; then set_cmd test "bundle exec rspec" manifest:Gemfile; else set_cmd test "bundle exec rake test" manifest:Gemfile; fi
  fi
  has mix.exs && set_cmd test "mix test" manifest:mix.exs
  if has Package.swift; then
    set_cmd test "swift test" manifest:Package.swift; set_cmd build "swift build" manifest:Package.swift
  fi
  if has composer.json; then
    if jq -e '.scripts.test' "$dir/composer.json" >/dev/null 2>&1; then set_cmd test "composer test" manifest:composer.json
    else set_cmd test "vendor/bin/phpunit" manifest:composer.json
    fi
  fi
  return 0
}

command_pattern='(^|[^a-z])(test|tests|lint|typecheck|type-check|tsc|build|check|pytest|rspec|clippy|vet|mypy|ruff|eslint|phpunit|xcodebuild|fastlane|shellcheck)([^a-z]|$)'

only_commands() {
  awk -v max="$max_hints" -v pat="$command_pattern" '
    { body = $0; sub(/^[^ ]+:[0-9]+: +/, "", body) }
    body ~ /^#/ || tolower(body) !~ pat || seen[body]++ { next }
    { print; if (++n >= max) exit }
  '
}

doc_hints() {
  local f
  for f in "$dir"/AGENTS.md "$dir"/CLAUDE.md "$dir"/CONTRIBUTING*; do
    [ -f "$f" ] || continue
    awk -v f="${f#"$dir"/}" '
      /^ *```/ { fence = !fence; next }
      fence && NF { print f ":" NR ": " $0; next }
      { n = split($0, part, "`"); for (i = 2; i < n; i += 2) if (part[i] ~ / /) print f ":" NR ": " part[i] }
    ' "$f"
  done | only_commands
}

jenkins_hints() {
  awk -v f="$1" '
    jblock {
      end = index($0, jquote)
      if (end) {
        line = substr($0, 1, end - 1)
        sub(/^ +/, "", line)
        if (line != "") print f ":" NR ": " line
        jblock = 0
        next
      }
      if (NF) { sub(/^ +/, ""); print f ":" NR ": " $0 }
      next
    }
    match($0, /(^|[^A-Za-z0-9_])sh([ \t(]+(script:[ \t]*)?)?(\047\047\047|""")/) {
      jquote = substr($0, RSTART + RLENGTH - 3, 3)
      rest = substr($0, RSTART + RLENGTH)
      if (index(rest, jquote)) {
        rest = substr(rest, 1, index(rest, jquote) - 1)
      } else {
        jblock = 1
      }
      sub(/^ +/, "", rest)
      if (rest != "") print f ":" NR ": " rest
      next
    }
    match($0, /(^|[^A-Za-z0-9_])sh([ \t(]+(script:[ \t]*)?)?(\047[^\047]+\047|"[^"]+")/) {
      s = substr($0, RSTART, RLENGTH)
      sub(/^[^\047"]*[\047"]/, "", s)
      sub(/[\047"]$/, "", s)
      print f ":" NR ": " s
    }
  ' "$2"
}

ci_hints() {
  local f rel
  for f in "$dir"/.github/workflows/*.yml "$dir"/.github/workflows/*.yaml "$dir/.gitlab-ci.yml" "$dir/.circleci/config.yml" "$dir/Jenkinsfile"; do
    [ -f "$f" ] || continue
    rel=${f#"$dir"/}
    if [ "$rel" = Jenkinsfile ]; then
      jenkins_hints "$rel" "$f"
      continue
    fi
    awk -v f="$rel" '
      function indent(s) { match(s, /^ */); return RLENGTH }
      block && NF && indent($0) <= block_indent { block = 0 }
      block && NF { sub(/^ +/, ""); print f ":" NR ": " $0; next }
      /^ *-? *(run|command): *[|>][+-]?[0-9]*[+-]? *( #.*)?$/ { match($0, /(run|command):/); block = 1; block_indent = RSTART - 1; next }
      /^ *-? *(run|command): / { sub(/^ *-? *(run|command): */, ""); print f ":" NR ": " $0; next }
      /^ *- / && f !~ /workflows/ { sub(/^ *- */, ""); print f ":" NR ": " $0 }
    ' "$f"
  done | grep -vE ': (uses:|echo )' | only_commands
}

json_lines() { jq -R . | jq -s -c .; }

configured=$(bash "$config_sh" "$dir" '.commands | if type == "object" then . else {} end')
for k in "${keys[@]}"; do
  set_cmd "$k" "$(jq -r --arg k "$k" '.[$k] | select(type == "string" and length > 0)' <<<"${configured:-"{}"}")" config
done
manifests

need_hints=0
for k in "${keys[@]}"; do [ "$(source_of "$k")" = config ] || need_hints=1; done
hints=null
[ "$need_hints" = 1 ] && hints=$(jq -n -c --argjson docs "$(doc_hints | json_lines)" --argjson ci "$(ci_hints | json_lines)" '{docs: $docs, ci: $ci}')

out=$(jq -n -c --argjson hints "$hints" '{hints: $hints}')
for k in "${keys[@]}"; do
  if [ -n "$(cmd_of "$k")" ]; then
    out=$(jq -c --arg k "$k" --arg c "$(cmd_of "$k")" --arg s "$(source_of "$k")" '.[$k] = {cmd: $c, source: $s}' <<<"$out")
  else
    out=$(jq -c --arg k "$k" '.[$k] = null' <<<"$out")
  fi
done
jq -c '{test, lint, typecheck, build} + (if .hints then {hints} else {} end)' <<<"$out"
