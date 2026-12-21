#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

DC="$(cd "$(dirname "$0")" && pwd)/detect-commands.sh"
T="$(mktemp -d)"
export DC T SDLC_CONFIG_HOME="$T/userconfig"
trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
repo() { rm -rf "$T/r" && mkdir -p "$T/r" && git -C "$T/r" init -q; }
dc() { bash "$DC" "$T/r"; }
q() { dc | jq -e "$1" >/dev/null; }
export -f dc q

echo "# detect-commands.sh manifests"
repo
check "empty repo: every key null, empty hints" 'q "[.test,.lint,.typecheck,.build] == [null,null,null,null] and .hints == {docs: [], ci: []}"'
echo '{"scripts":{"test":"vitest","lint":"eslint .","type-check":"tsc","build":"vite build"}}' > "$T/r/package.json"
check "package.json without lockfile → npm" 'q ".test == {cmd: \"npm run test\", source: \"manifest:package.json\"}"'
touch "$T/r/pnpm-lock.yaml"
check "pnpm lockfile → pnpm for every script" 'q ".test.cmd == \"pnpm run test\" and .lint.cmd == \"pnpm run lint\" and .typecheck.cmd == \"pnpm run type-check\" and .build.cmd == \"pnpm run build\""'
rm "$T/r/pnpm-lock.yaml"; touch "$T/r/yarn.lock"
check "yarn lockfile → yarn" 'q ".test.cmd == \"yarn run test\""'
echo '{"scripts":{}}' > "$T/r/package.json"
check "package.json without scripts → null" 'q ".test == null"'
repo
printf 'test:\n\tgo test\nlint:\n\techo\n' > "$T/r/Makefile"
echo 'module x' > "$T/r/go.mod"
check "multi-target make rule" 'printf "lint test:\n\techo\n" > $T/r/Makefile; q ".test.cmd == \"make test\" and .lint.cmd == \"make lint\""'
printf 'test = a:b\nlint ?= $(X):y\nbuild += -o a:b\ncheck ::= x\ntypecheck::=x\n' > "$T/r/Makefile"
check "make variable assignments are not targets" 'q "[.test,.lint,.build,.typecheck | .source // empty] | all(. != \"manifest:Makefile\")"'
printf 'test::\n\techo\nbuild: VAR=1\n' > "$T/r/Makefile"
check "double-colon rules and target-specific variables are targets" 'q ".test.cmd == \"make test\" and .build.cmd == \"make build\""'
printf 'test:\n\tgo test\nlint:\n\techo\n' > "$T/r/Makefile"
check "Makefile targets beat go.mod" 'q ".test.cmd == \"make test\" and .lint.cmd == \"make lint\" and .build.cmd == \"go build ./...\""'
repo
printf 'build *args:\n  cargo build\ntest arg="x":\n  cargo test\nlint := "no"\n' > "$T/r/justfile"
check "just recipes with parameters; := is not a recipe" 'q ".build.cmd == \"just build\" and .test.cmd == \"just test\" and .lint == null"'
repo
printf '[tool.ruff]\n[tool.mypy]\n' > "$T/r/pyproject.toml"; touch "$T/r/uv.lock"
check "pyproject with uv, ruff, mypy" 'q ".test.cmd == \"uv run pytest\" and .lint.cmd == \"uv run ruff check .\" and .typecheck.cmd == \"uv run mypy .\""'
repo
touch "$T/r/Cargo.toml"
check "Cargo.toml" 'q ".test.cmd == \"cargo test\" and .lint.cmd == \"cargo clippy\""'
repo
touch "$T/r/pom.xml" "$T/r/mvnw"
check "pom.xml with wrapper" 'q ".test.cmd == \"./mvnw test\""'

echo "# detect-commands.sh config"
repo
echo '{"scripts":{"test":"vitest","lint":"eslint ."}}' > "$T/r/package.json"
mkdir -p "$T/r/.sdlc" && echo '{"commands":{"test":"pnpm vitest run"}}' > "$T/r/.sdlc/config.json"
check "config beats manifest, per key" 'q ".test == {cmd: \"pnpm vitest run\", source: \"config\"} and .lint.source == \"manifest:package.json\""'
check "some key not from config → hints present" 'q ".hints != null"'
echo '{"commands":{"test":"a","lint":"b","typecheck":"c","build":"d"}}' > "$T/r/.sdlc/config.json"
check "every key from config → no hints" 'q "has(\"hints\") | not"'
mkdir -p "$SDLC_CONFIG_HOME" && echo '{"commands":{"build":"user-build"}}' > "$SDLC_CONFIG_HOME/config.json"
rm "$T/r/.sdlc/config.json"
check "user config commands apply" 'q ".build == {cmd: \"user-build\", source: \"config\"}"'
rm "$SDLC_CONFIG_HOME/config.json"
echo '{"commands":"pnpm test"}' > "$T/r/.sdlc/config.json"
check "non-object commands string falls back without stderr errors" 'out=$(dc 2>$T/dc.err); [ ! -s "$T/dc.err" ] && jq -e ".test == {cmd: \"npm run test\", source: \"manifest:package.json\"}" <<<"$out" >/dev/null'
echo '{"commands":false}' > "$T/r/.sdlc/config.json"
check "non-object commands false falls back without stderr errors" 'out=$(dc 2>$T/dc.err); [ ! -s "$T/dc.err" ] && jq -e ".test == {cmd: \"npm run test\", source: \"manifest:package.json\"}" <<<"$out" >/dev/null'
echo '{"commands":{"test":123,"lint":true,"build":""}}' > "$T/r/.sdlc/config.json"
check "non-string and empty command values are ignored" 'out=$(dc 2>$T/dc.err); [ ! -s "$T/dc.err" ] && jq -e ".test.source == \"manifest:package.json\" and .lint.source == \"manifest:package.json\" and .build == null" <<<"$out" >/dev/null'
rm "$T/r/.sdlc/config.json"

echo "# detect-commands.sh hints"
repo
printf '# Agents\n\nRun `pnpm test` before you commit; see `README.md`.\n\n```sh\npnpm typecheck\n# a comment about tests\n```\n' > "$T/r/AGENTS.md"
cp "$T/r/AGENTS.md" "$T/r/CLAUDE.md"
mkdir -p "$T/r/.github/workflows"
printf 'jobs:\n  t:\n    steps:\n      - uses: actions/checkout@v4\n      - run: pnpm install\n      - run: |\n          pnpm lint\n          pnpm test --coverage\n      - name: n\n        run: echo test\n' > "$T/r/.github/workflows/test.yml"
check "inline and fenced doc commands, with file:line" 'q ".hints.docs == [\"AGENTS.md:3: pnpm test\", \"AGENTS.md:6: pnpm typecheck\"]"'
check "CLAUDE.md duplicates of AGENTS.md lines are dropped" 'q "[.hints.docs[] | select(startswith(\"CLAUDE.md\"))] == []"'
check "CI run lines and run blocks, not install, uses or echo" 'q ".hints.ci == [\".github/workflows/test.yml:7: pnpm lint\", \".github/workflows/test.yml:8: pnpm test --coverage\"]"'
check "a CI file named test.yml does not make every line a hint" 'q "[.hints.ci[] | select(test(\"install\"))] == []"'
printf 'Run `make test` first.\n' > "$T/r/CONTRIBUTING.md"
check "CONTRIBUTING hints found when run from another directory" '(cd / && q "[.hints.docs[] | select(startswith(\"CONTRIBUTING.md\"))] == [\"CONTRIBUTING.md:1: make test\"]")'
printf 'jobs:\n  t:\n    steps:\n      - run: |\n          pnpm lint\n        env:\n          CHECK_MODE: lint\n' > "$T/r/.github/workflows/env.yml"
check "sibling step keys end a run block" 'q "[.hints.ci[] | select(test(\"CHECK_MODE\"))] == []" && q "[.hints.ci[] | select(test(\"env.yml:5: pnpm lint\"))] | length == 1"'
printf 'jobs:\n  t:\n    steps:\n      - run: |+ # run tests\n          pnpm run test:unit\n      - run: |2\n          pnpm run typecheck\n' > "$T/r/.github/workflows/blocks.yml"
check "block-scalar headers with +, indent digit or comment are parsed" 'q "[.hints.ci[] | select(test(\"blocks.yml:5: pnpm run test:unit\"))] | length == 1" && q "[.hints.ci[] | select(test(\"blocks.yml:7: pnpm run typecheck\"))] | length == 1"'
mkdir -p "$T/r/.circleci"
printf 'jobs:\n  b:\n    steps:\n      - run:\n          name: Test\n          command: yarn test\n      - run:\n          name: Multi\n          command: |-\n            yarn lint\n' > "$T/r/.circleci/config.yml"
check "CircleCI map-form command lines and blocks are parsed" 'q "[.hints.ci[] | select(. == \".circleci/config.yml:6: yarn test\")] | length == 1" && q "[.hints.ci[] | select(. == \".circleci/config.yml:10: yarn lint\")] | length == 1"'
printf 'pipeline {\n  stages {\n    stage("Test") {\n      steps {\n        sh "make test"\n        sh(script: \x27make lint\x27, returnStdout: true)\n        sh \x27\x27\x27\n          make typecheck\n        \x27\x27\x27\n      }\n    }\n  }\n}\n' > "$T/r/Jenkinsfile"
check "Jenkinsfile sh single-line, map-form and multiline steps are parsed" 'q "[.hints.ci[] | select(. == \"Jenkinsfile:5: make test\")] | length == 1" && q "[.hints.ci[] | select(. == \"Jenkinsfile:6: make lint\")] | length == 1" && q "[.hints.ci[] | select(. == \"Jenkinsfile:8: make typecheck\")] | length == 1"'
for i in $(seq 1 30); do echo "- run: pnpm test:$i" >> "$T/r/.github/workflows/test.yml"; done
check "hints are capped at 15 per kind" 'q ".hints.ci | length == 15"'

echo
if [ "$fails" = 0 ]; then echo "all passed"; else echo "$fails failed"; exit 1; fi
