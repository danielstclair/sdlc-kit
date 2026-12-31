#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../../.." && pwd)"
RUN="$PLUGIN/skills/sdlc/factory/run.sh"
PRE="$PLUGIN/skills/sdlc/preflight.sh"
T="$(mktemp -d)"
export PLUGIN SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$T/factory" SDLC_GUARD_DIR="$T/guard" SDLC_FACTORY_NO_OPEN=1 CI_RUN_ID_POLL=0
export SDLC_FACTORY_PORT=$((20000 + RANDOM % 20000)) PATH="$T/bin:$PATH"
unset CLAUDE_CODE_SESSION_ID
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
stage() { cat "$SDLC_FACTORY_HOME/stage/$1" 2>/dev/null; }
run() { jq -r ".$2 // empty" "$SDLC_FACTORY_HOME/runs/$1.json"; }
cleanup() { kill "$(cat "$SDLC_FACTORY_HOME/dashboard.pid" 2>/dev/null)" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

mkdir -p "$T/bin" "$T/home/.claude" "$SDLC_GUARD_DIR"
cat > "$T/bin/gh" <<'EOF'
#!/bin/sh
[ -f "${GH_CHECKS:-}" ] || exit 0
[ -n "${GH_PR_CHECKS_ERROR:-}" ] && [ "$1 $2" = "pr checks" ] && { echo "$GH_PR_CHECKS_ERROR" >&2; exit 1; }
case "$1 $2 $*" in
  "api repos/"*check-runs*) jq length "$GH_CHECKS" ;;
  "api repos/"*) echo 0 ;;
  *--watch*) ;;
  "pr checks"*) jq -r "$(echo "$@" | sed 's/.*--jq //')" "$GH_CHECKS" ;;
  "pr view"*) jq -r "$(echo "$@" | sed 's/.*--jq //')" "$GH_PR" ;;
esac
exit 0
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/acli"
chmod +x "$T/bin/"*

for r in a b; do
  mkdir -p "$T/roots/SQUAD/$r"
  git -C "$T/roots/SQUAD/$r" init -q -b main
  git -C "$T/roots/SQUAD/$r" remote add origin "git@github.com:org/$r.git"
  git -C "$T/roots/SQUAD/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
A="$T/roots/SQUAD/a" B="$T/roots/SQUAD/b"
WT="$A/.claude/worktrees/A-1"
git -C "$A" worktree add -q --no-track -b A-1 "$WT" main

echo "# repo resolution"
check "scan SDLC_REPO_ROOTS finds org/a" '[ "$(SDLC_REPO_ROOTS=$T/roots bash $RUN repo org/a)" = "$A" ]'
check "hit cached in repos.json" '[ "$(jq -r ".[\"org/a\"]" $SDLC_FACTORY_HOME/repos.json)" = "$A" ]'
check "cached lookup needs no scan" '[ "$(bash $RUN repo org/a)" = "$A" ]'
check "unknown repo exits 1" '! bash $RUN repo org/nope >/dev/null'

echo "# tracker"
TRACKER="$PLUGIN/skills/sdlc/tracker.sh"
check "defaults to Jira when acli is authed" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$A")" = jira ]'
printf '%s\n' 'Issue tracker: linear' > "$A/CLAUDE.md"
check "reads the Claude setting" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$A")" = linear ]'
printf '%s\n' 'Issue tracker: Jira' > "$A/AGENTS.md"
check "AGENTS.md takes precedence" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$A")" = jira ]'
printf '%s\n' '- **Issue tracker:** Linear' > "$B/AGENTS.md"
check "reads the Codex setting" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$B")" = linear ]'
check "the environment takes precedence" '[ "$(SDLC_TRACKER=jira bash "$TRACKER" "$B")" = jira ]'
C="$T/trk"; mkdir -p "$C"
printf '%s\n' 'Issue tracker: GitHub' > "$C/CLAUDE.md"
check "CLAUDE.md GitHub → github" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$C")" = github ]'
printf '%s\n' '- **Issue tracker:** GitHub Issues' > "$C/CLAUDE.md"
check "bold GitHub Issues line → github" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$C")" = github ]'
check "SDLC_TRACKER=github → github" '[ "$(SDLC_TRACKER=github bash "$TRACKER" "$B")" = github ]'
printf '%s\n' 'Issue tracker: githubber' > "$C/CLAUDE.md"
check "unknown tracker word → jira" '[ "$(SDLC_TRACKER= bash "$TRACKER" "$C")" = jira ]'
mkdir -p "$T/unauthed"
printf '#!/bin/sh\nexit 1\n' > "$T/unauthed/acli"
chmod +x "$T/unauthed/acli"
N="$T/noconfig"; mkdir -p "$N"; git -C "$N" init -q -b main
check "no config and acli not authed → file" '[ "$(PATH=$T/unauthed:$PATH SDLC_TRACKER= bash "$TRACKER" "$N")" = file ]'
check "unknown tracker word with acli not authed → file" 'printf "%s\n" "Issue tracker: githubber" > $N/CLAUDE.md; [ "$(PATH=$T/unauthed:$PATH SDLC_TRACKER= bash "$TRACKER" "$N")" = file ]; rc=$?; rm $N/CLAUDE.md; [ $rc = 0 ]'
check "explicit Issue tracker: jira beats the acli probe" 'printf "%s\n" "Issue tracker: jira" > $N/AGENTS.md; [ "$(PATH=$T/unauthed:$PATH SDLC_TRACKER= bash "$TRACKER" "$N")" = jira ]; rc=$?; rm $N/AGENTS.md; [ $rc = 0 ]'
check "preflight on a no-config repo without authed acli passes on file" 'out=$(PATH=$T/unauthed:$PATH SDLC_TRACKER= HOME=$T/home bash $PRE "$N"); [ $? = 0 ] && grep -q "tracker: file (default)" <<<"$out" && ! grep -q acli <<<"$out"'

echo "# preflight"
check "git push:* matches a bare push" 'bash $PRE match "Bash(git push:*)" "git push" >/dev/null'
check "npm install * ignores npm ci" '! bash $PRE match "Bash(npm install *)" "npm ci" >/dev/null'
check "git rebase:* ignores merge" '! bash $PRE match "Bash(git rebase:*)" "git merge --no-edit origin/main" >/dev/null'
check "mid-pattern wildcard" 'bash $PRE match "Bash(gh * view 1)" "gh pr view 1" >/dev/null'
check "non-Bash rule ignored" '! bash $PRE match "Edit(.env)" "" >/dev/null'
mkdir -p "$A/.claude"
echo '{"permissions": {"defaultMode": "plan", "ask": ["Bash(git commit *)"], "deny": ["Bash(rm *)", "Read(*.env)"]}}' > "$A/.claude/settings.json"
git -C "$A" add .claude/settings.json && git -C "$A" -c user.name=t -c user.email=t@t commit -q -m rules
git -C "$WT" -c user.name=t -c user.email=t@t merge -q --ff-only main
out=$(cd "$T" && HOME="$T/home" bash "$RUN" preflight "$A"); rc=$?
check "preflight takes a dir, not the cwd" '[ $rc = 0 ] && grep -q "^OK    git repo .*/roots/SQUAD/a$" <<<"$out"'
check "GitHub tracker needs no acli" 'out=$(SDLC_TRACKER=github HOME=$T/home bash $PRE "$A"); grep -q "^OK    tracker: github" <<<"$out" && ! grep -q acli <<<"$out"'
check "defaultMode: plan is a WARN, not a FAIL" 'grep -q "^WARN  defaultMode: plan" <<<"$out" && ! grep -q FAIL <<<"$out"'
check "repo Bash rules listed as INFO" 'grep -q "^INFO.*Bash(rm \*).*Bash(git commit \*)" <<<"$out"'
check "non-repo dir fails" '! HOME=$T/home bash $RUN preflight $T >/dev/null'
printf '#!/bin/sh\nexit 1\n' > "$T/bin/acli"
cat > "$T/bin/sous" <<'EOF'
#!/bin/sh
case "$1 ${2:-}" in
  "projects "*) echo '[]' ;;
  "show S-9") echo '{"id":"S-9","project":"S"}' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$T/bin/acli" "$T/bin/sous"
check "Sous key passes preflight in a Jira repo without acli" 'out=$(SDLC_TRACKER= HOME=$T/home bash $RUN preflight "$A" S-9); [ $? = 0 ] && grep -q "^OK    tracker: sous" <<<"$out"'
check "same repo without the key needs acli" '! SDLC_TRACKER= HOME=$T/home bash $RUN preflight "$A" >/dev/null'
printf '#!/bin/sh\nexit 0\n' > "$T/bin/acli"
rm "$T/bin/sous"

echo "# guard"
g() { jq -cn --arg c "$1" --arg d "${2:-$A}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
e() { jq -cn --arg p "$1" --arg d "$A" '{tool_name: "Edit", tool_input: {file_path: $p}, cwd: $d}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
check "silent without a factory marker" '[ -z "$(g "git -C $WT rebase main")" ]'
touch "$SDLC_GUARD_DIR/A-1.unattended"
check "rebase via -C denied" 'g "git -C $WT pull --rebase origin main" | grep -q "\"deny\""'
check "merge allowed" '[ -z "$(g "git -C $WT merge --no-edit origin/main")" ]'
check "push plus gh pr create --base main allowed" '[ -z "$(g "git -C $WT push -u origin HEAD && gh pr create --base main --title t --body-file -")" ]'
check "git -C <wt> push from a main cwd allowed" '[ -z "$(g "git -C $WT push -u origin HEAD" "$A")" ]'
check "push to main denied" 'g "git -C $WT push origin HEAD:main" | grep -q "base branch"'
check "force push denied" 'g "git -C $WT push --force" | grep -q "force"'
check "push to refs/heads/main denied" 'g "git -C $WT push origin HEAD:refs/heads/main" | grep -q "base branch"'
check "push on a later line checked" 'g "$(printf "git -C $WT status\ngit -C $WT push --force")" | grep -q "force"'
check "git -c k=v rebase denied" 'g "git -c core.editor=true -C $WT rebase main" | grep -q "rebasing"'
check "pushing a branch named like a base suffix allowed" '[ -z "$(g "git -C $WT push origin HEAD:A-1-dev-fix")" ]'
check "repo deny rule honored" 'g "rm -rf $WT/x" "$WT" | grep -q "\"deny\".*Bash(rm \*)"'
check "repo ask rule matches git -C x commit" 'g "git -C $WT commit -F -" | grep -q "\"ask\".*git commit"'
check "(cd <wt> && …) resolves the worktree and its rules" 'g "(cd $WT && git commit -F -)" "$A" | grep -q "\"ask\".*git commit"'
touch "$SDLC_GUARD_DIR/A-1.away"
profile() { bash "$PLUGIN/skills/guards/guards.sh" "$1" >/dev/null; }
check "away mode goes on past a repo ask rule, a workflow edit and a rebase" '[ -z "$(g "git -C $WT commit -F -")" ] && [ -z "$(e "$WT/.github/workflows/ci.yml")" ] && [ -z "$(g "git -C $WT rebase origin/main")" ]'
check "away mode keeps the hard lines" 'g "git -C $WT push --force" | grep -q force && g "git -C $WT push origin HEAD:main" | grep -q "base branch" && g "git -C $WT rm x && rm -rf y" | grep -q "Bash(rm" && g "gh pr merge 1" "$WT" | grep -q merging && e "$WT/.env" | grep -q deny'
check "staging an .env file is denied, its example is not" 'g "git -C $WT add -f app/.env.local" | grep -q "staging an .env" && g "git -C $WT add x .env" | grep -q "staging an .env" && [ -z "$(g "git -C $WT add .env.example src/a.env.ts")" ]'
check "an .env elsewhere on the line is not staged" '[ -z "$(g "git -C $WT add src/a.ts && git -C $WT log --grep \"Load .env first\"")" ] && [ -z "$(g "git -C $WT add src/a.ts && ls .env")" ] && g "git -C $WT status && git -C $WT add .env" | grep -q "staging an .env"'
check "a rebase with main checked out stays denied" 'g "git -C $A rebase origin/x && git -C $WT status" "$A" >/dev/null; touch $SDLC_GUARD_DIR/factory-A-1.run; git -C $A rev-parse --path-format=absolute --git-common-dir > $SDLC_GUARD_DIR/factory-A-1.run; g "git -C $A rebase origin/x" | grep -q rebasing; rc=$?; rm $SDLC_GUARD_DIR/factory-A-1.run; [ $rc = 0 ]'
bash "$PLUGIN/skills/guards/guards.sh" on rules >/dev/null
check "a guard switched on by name beats the relaxed profile" 'g "git -C $WT commit -F -" | grep -q "\"deny\".*away mode"'
profile strict
check "strict profile: away mode denies a repo ask rule instead of prompting" 'g "git -C $WT commit -F -" | grep -q "\"deny\".*away mode" && grep -q "away mode" $SDLC_GUARD_DIR/A-1.denied'
rm -f "$SDLC_GUARD_DIR/A-1.away"
check "go -C <wt> resolves the worktree; later segments checked" 'g "go -C $WT vet ./... && rm -rf $WT/x" "$A" | grep -q "\"deny\".*Bash(rm \*)"'
check "cargo --manifest-path resolves the worktree" 'g "cargo test --manifest-path $WT/Cargo.toml && rm -rf $WT/x" "$A" | grep -q "\"deny\""'
check "denials logged" 'grep -q "repo rule Bash(rm \*)" $SDLC_GUARD_DIR/A-1.denied'
check ".env edit denied via file path" 'e "$WT/app/.env.local" | grep -q deny'
check "workflow edit denied without allow marker" 'e "$WT/.github/workflows/ci.yml" | grep -q deny'
touch "$SDLC_GUARD_DIR/A-1.allow-workflows"
check "workflow edit allowed with allow marker" '[ -z "$(e "$WT/.github/workflows/ci.yml")" ]'
codex_guard() {
  jq -cn --arg tool "$1" --arg command "$2" --arg cwd "$WT" \
    '{tool_name:$tool,tool_input:{command:$command},cwd:$cwd}' \
    | bash "$PLUGIN/skills/sdlc/guard.sh" codex
}
export SDLC_TEST_APPROVAL_LOG="$T/approval.log"
cat > "$T/bin/python3" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" >> "$SDLC_TEST_APPROVAL_LOG"
exit "${SDLC_TEST_APPROVAL:-1}"
EOF
chmod +x "$T/bin/python3"
check "Codex guard probe reports that the hook intercepted it" 'codex_guard Bash "bash $PLUGIN/skills/sdlc/guard.sh codex-probe" | grep -q "Codex factory guard is active"'
check "Codex allow leaves execution to Codex" '[ -z "$(SDLC_TEST_APPROVAL=0 codex_guard Bash "git commit -F -")" ]'
check "Codex asks about the exact command" 'grep -qx "git commit -F -" "$SDLC_TEST_APPROVAL_LOG"'
check "Codex denies a rejected prompt" 'SDLC_TEST_APPROVAL=1 codex_guard Bash "git commit -F -" | grep -q "\"deny\".*Bash(git commit"'
check "Codex denies an unavailable prompt" 'SDLC_TEST_APPROVAL=124 codex_guard Bash "git commit -F -" | grep -q "\"deny\".*Bash(git commit"'
check "Codex hard-denies without prompting" 'rm -f "$SDLC_TEST_APPROVAL_LOG"; codex_guard Bash "rm -rf x" | grep -q "\"deny\"" && [ ! -f "$SDLC_TEST_APPROVAL_LOG" ]'
touch "$SDLC_GUARD_DIR/A-1.away"
check "away mode: Codex denies without the approval dialog" 'rm -f "$SDLC_TEST_APPROVAL_LOG"; SDLC_TEST_APPROVAL=0 codex_guard Bash "git commit -F -" | grep -q "\"deny\".*away mode" && [ ! -f "$SDLC_TEST_APPROVAL_LOG" ]'
rm -f "$SDLC_GUARD_DIR/A-1.away"
patch=$'*** Begin Patch\n*** Update File: README.md\n*** Move to: .env.local\n*** End Patch'
check "Codex protects a patch move destination" 'codex_guard apply_patch "$patch" | grep -q "\"deny\".*\.env.local"'
patch=$'*** Begin Patch\n*** Add File: README.md\n*** Add File: .github/workflows/build.yml\n*** End Patch'
check "Codex allows approved workflow changes" '[ -z "$(codex_guard apply_patch "$patch")" ]'
rm -f "$SDLC_GUARD_DIR/A-1.allow-workflows"
check "Codex checks every file in a patch" 'codex_guard apply_patch "$patch" | grep -q "\"deny\".*\.github/workflows/build.yml"'
rm "$T/bin/python3"
agy_guard() {
  jq -cn --arg c "$1" --arg d "${2:-$A}" '{toolCall:{name:"run_command",args:{CommandLine:$c}},cwd:$d}' \
    | bash "$PLUGIN/skills/sdlc/guard.sh" agy
}
agy_edit() {
  jq -cn --arg p "$1" --arg t "${2:-edit_file}" --arg d "$A" '{toolCall:{name:$t,args:{Path:$p}},cwd:$d}' \
    | bash "$PLUGIN/skills/sdlc/guard.sh" agy
}
check "Antigravity guard allows safe command with {}" '[ "$(agy_guard "git -C $WT merge --no-edit origin/main")" = "{}" ]'
check "Antigravity guard denies rebase with protojson" 'agy_guard "git -C $WT rebase main" | jq -e ".decision == \"deny\" and (.reason | contains(\"rebasing\")) and (has(\"hookSpecificOutput\") | not)" >/dev/null'
check "Antigravity guard prompts natively on repo ask rule" 'agy_guard "git -C $WT commit -F -" | jq -e ".decision == \"ask\" and (.reason | contains(\"git commit\"))" >/dev/null'
touch "$SDLC_GUARD_DIR/A-1.away"
check "Antigravity away mode, strict: denies repo ask rule" 'agy_guard "git -C $WT commit -F -" | jq -e ".decision == \"deny\" and (.reason | contains(\"away mode\"))" >/dev/null'
rm -f "$SDLC_GUARD_DIR/A-1.away"
check "Antigravity edit_file denies .env*" 'agy_edit "$WT/app/.env.local" edit_file | jq -e ".decision == \"deny\"" >/dev/null'
check "Antigravity write_file denies workflow edit without marker" 'agy_edit "$WT/.github/workflows/ci.yml" write_file | jq -e ".decision == \"deny\"" >/dev/null'
rm -f "$SDLC_GUARD_DIR"/A-1.*

profile relaxed

echo "# on-pr-create"
p() { jq -cn --arg c "$1" --arg d "$A" '{tool_input: {command: $c}, tool_response: "https://github.com/org/a/pull/9", cwd: $d}' | bash "$PLUGIN/skills/check-pr/on-pr-create.sh"; }
check "hints outside a factory run" 'p "gh pr create --repo org/a --head A-1 --title \"[A-1] x\"" | jq -e '\''.hookSpecificOutput.additionalContext | contains("Do not ask")'\'' >/dev/null'
touch "$SDLC_GUARD_DIR/A-1.unattended"
check "silent in a factory run (key from --head)" '[ -z "$(p "gh pr create --repo org/a --head A-1 --title x")" ]'
rm -f "$SDLC_GUARD_DIR/A-1.unattended"
codex_pr_hook() {
  jq -cn --arg command "$1" --argjson response "$2" --arg cwd "$WT" \
    '{tool_name:"Bash",tool_input:{command:$command},tool_response:$response,cwd:$cwd}' \
    | bash "$PLUGIN/skills/check-pr/on-pr-create.sh" codex
}
pr_response='{"output":"https://github.com/org/a/pull/9\n","exit_code":0}'
check "Codex hints without starting the skill" 'codex_pr_hook "gh pr create" "$pr_response" | jq -e '\''.hookSpecificOutput.additionalContext | contains("Do not ask and do not start it") and contains("https://github.com/org/a/pull/9")'\'' >/dev/null'
check "Codex ignores an unrelated shell command" '[ -z "$(codex_pr_hook "gh pr view" "$pr_response")" ]'
check "Codex ignores URLs in the command" '[ -z "$(codex_pr_hook "gh pr create --body https://github.com/org/a/pull/8" "\"failed\"")" ]'
check "Codex ignores failed shell calls" '[ -z "$(codex_pr_hook "gh pr create" "${pr_response/\"exit_code\":0/\"exit_code\":1}")" ]'
touch "$SDLC_GUARD_DIR/A-1.unattended"
check "Codex stays silent in a factory worktree" '[ -z "$(codex_pr_hook "gh pr create" "$pr_response")" ]'
rm -f "$SDLC_GUARD_DIR/A-1.unattended"
agy_pr_hook() {
  jq -cn --arg c "$1" --arg r "$2" --arg e "${3:-}" --arg d "$WT" \
    '{toolCall:{name:"run_command",args:{CommandLine:$c}},result:$r,error:$e,cwd:$d}' \
    | bash "$PLUGIN/skills/check-pr/on-pr-create.sh" agy
}
check "Antigravity appends check-pr hint via overwriteResult" 'agy_pr_hook "gh pr create" "https://github.com/org/a/pull/9" | jq -e '\''(.overwriteResult | startswith("https://github.com/org/a/pull/9\n\n")) and (.overwriteResult | contains("/check-pr https://github.com/org/a/pull/9"))'\'' >/dev/null'
check "Antigravity ignores unrelated commands with {}" '[ "$(agy_pr_hook "gh pr view" "https://github.com/org/a/pull/9")" = "{}" ]'
check "Antigravity ignores errored commands with {}" '[ "$(agy_pr_hook "gh pr create" "https://github.com/org/a/pull/9" "exit status 1")" = "{}" ]'
check "Antigravity ignores empty result with {}" '[ "$(agy_pr_hook "gh pr create" "")" = "{}" ]'
touch "$SDLC_GUARD_DIR/A-1.unattended"
check "Antigravity stays silent in a factory worktree" '[ "$(agy_pr_hook "gh pr create" "https://github.com/org/a/pull/9")" = "{}" ]'
rm -f "$SDLC_GUARD_DIR/A-1.unattended"

echo "# adf.jq"
adf='{"fields":{"summary":"Fix it","description":{"type":"doc","content":[
  {"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"Acceptance criteria"}]},
  {"type":"paragraph","content":[{"type":"text","text":"AC1 — works"}]},
  {"type":"bulletList","content":[{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"Given a"}]},
    {"type":"bulletList","content":[{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"nested"}]}]}]}]}]},
  {"type":"codeBlock","content":[{"type":"text","text":"npm test"}]}]}}}'
md=$(jq -r -f "$PLUGIN/skills/fetch-ticket/adf.jq" <<<"$adf")
check "adf.jq renders summary, heading, list nesting, code" 'grep -qx "# Fix it" <<<"$md" && grep -qx "## Acceptance criteria" <<<"$md" && grep -qx "AC1 — works" <<<"$md" && grep -qx -- "- Given a" <<<"$md" && grep -qx -- "  - nested" <<<"$md" && grep -qx "npm test" <<<"$md"'
md=$(jq -r -f "$PLUGIN/skills/fetch-ticket/adf.jq" <<<'{"fields":{"summary":"s","description":null}}')
check "adf.jq tolerates a null description" '[ "$md" = "# s" ]'
md=$(jq -r -f "$PLUGIN/skills/fetch-ticket/adf.jq" <<<'{"fields":{"summary":"s","labels":["ready-for-human","Q2"],"description":null}}')
check "adf.jq lists labels under the summary" '[ "$md" = "# s
Labels: ready-for-human, Q2" ]'

echo "# setup-deps"
nb="$T/home/.nvm/versions/node/v24.1.0/bin"
mkdir -p "$nb" "$T/main/app" "$T/wt/app"
printf '#!/bin/sh\necho v24.1.0\n' > "$nb/node"
printf '#!/bin/sh\necho "$(command -v node) $*" >> "%s/npm.log"\n' "$T" > "$nb/npm"
chmod +x "$nb/node" "$nb/npm"
echo 24 > "$T/wt/app/.nvmrc"
echo '{"lockfileVersion": 3}' > "$T/wt/app/package-lock.json"
echo '{"lockfileVersion": 2}' > "$T/main/app/package-lock.json"
sd() { HOME="$T/home" BUN=/nonexistent bash "$PLUGIN/skills/implement/setup-deps.sh" "$T/main/app" "$T/wt/app"; }
out=$(sd)
check "no bun → npm ci under the .nvmrc node" 'grep -q "^OK deps via npm, node v24.1.0" <<<"$out" && grep -q "^$nb/node --prefix $T/wt/app ci" $T/npm.log'
cp "$T/wt/app/package-lock.json" "$T/main/app/package-lock.json"
sleep 1; mkdir -p "$T/main/app/node_modules/x"; : > "$T/npm.log"
out=$(sd)
check "matching lockfile → clone from main, then prepare" 'grep -q "via clone" <<<"$out" && [ -d $T/wt/app/node_modules/x ] && grep -q "run prepare --if-present" $T/npm.log'
echo 18 > "$T/wt/app/.nvmrc"
check ".nvmrc with no installed match fails loudly" '! sd >/dev/null'
mkdir -p "$T/sys" "$T/nonvm/app"
printf '#!/bin/sh\necho v22.0.0\n' > "$T/sys/node"
printf '#!/bin/sh\necho "sys $*" >> "%s/npm.log"\n' "$T" > "$T/sys/npm"
chmod +x "$T/sys/node" "$T/sys/npm"
echo '{"lockfileVersion": 3}' > "$T/nonvm/app/package-lock.json"
: > "$T/npm.log"
check "package-lock, no .nvmrc, no nvm → npm ci with the PATH node" 'out=$(HOME=$T/empty PATH=$T/sys:$PATH BUN=/nonexistent bash $PLUGIN/skills/implement/setup-deps.sh $T/nonvm/main $T/nonvm/app); [ $? = 0 ] && grep -q "^OK deps via npm, node v22.0.0" <<<"$out" && grep -q "^sys --prefix $T/nonvm/app ci" $T/npm.log'
for tool in pnpm uv cargo; do printf '#!/bin/sh\necho "$(pwd) %s $*" >> "%s/deps.log"\n' "$tool" "$T" > "$T/bin/$tool"; chmod +x "$T/bin/$tool"; done
mkdir -p "$T/py" "$T/rs" "$T/pn" "$T/none"
: > "$T/py/uv.lock"; : > "$T/rs/Cargo.lock"; : > "$T/pn/pnpm-lock.yaml"
sdx() { HOME="$T/home" bash "$PLUGIN/skills/implement/setup-deps.sh" "$T/main/$1" "$T/$1"; }
check "uv.lock → uv sync --frozen in the dir" 'sdx py | grep -q "^OK deps via uv" && grep -qx "$T/py uv sync --frozen" $T/deps.log'
check "Cargo.lock → cargo fetch --locked" 'sdx rs | grep -q "^OK deps via cargo" && grep -qx "$T/rs cargo fetch --locked" $T/deps.log'
check "pnpm-lock.yaml with no .nvmrc → pnpm frozen install" 'sdx pn | grep -q "^OK deps via pnpm" && grep -qx "$T/pn pnpm install --frozen-lockfile" $T/deps.log'
check "no known lockfile → OK skip" 'sdx none | grep -q "^OK no lockfile"'
: > "$T/none/poetry.lock"
check "missing tool fails loudly" 'out=$(PATH=/usr/bin:/bin sdx none); [ $? = 1 ] && grep -q "^FAIL poetry not on PATH" <<<"$out"'
rm "$T/bin/pnpm" "$T/bin/uv" "$T/bin/cargo"

echo "# factory"
bash "$RUN" enqueue "A-1@$A" "A-2@$A" "B-1@$B" "B-2@$B" >/dev/null
check "enqueue skips a queued key" 'bash $RUN enqueue "A-1@$A" | grep -q skip'
check "queue lines are KEY<TAB>dir<TAB>batch" '[ "$(cut -f2 $SDLC_FACTORY_HOME/queue | sort -u | wc -l)" -eq 2 ] && [ "$(cut -f3 $SDLC_FACTORY_HOME/queue | sort -u | wc -l)" -eq 1 ]'
sleep 30 & owner=$!
c1=$(SDLC_FACTORY_OWNER=$owner bash "$RUN" claim 2)
check "claim returns MAX keys with their dirs" '[ "$c1" = "A-1	$A
A-2	$A" ]'
check "claim arms the guard and sets preflight" '[ -f $SDLC_GUARD_DIR/A-1.unattended ] && [ "$(stage A-1)" = preflight ] && [ "$(run A-1 owner)" = $owner ]'
check "machine-wide cap: another session gets nothing" '[ -z "$(SDLC_FACTORY_OWNER=$$ bash $RUN claim)" ]'
check "claim arms a repo-wide factory marker" '[ "$(cat $SDLC_GUARD_DIR/factory-A-1.run)" = "$(git -C $A rev-parse --path-format=absolute --git-common-dir)" ]'
check "gh pr merge --repo from the parent checkout denied" 'g "gh pr merge 7 --repo org/a --squash" "$A" | grep -q "\"deny\".*merging"'
check "push to main from the parent checkout denied" 'g "git push origin HEAD:refs/heads/main" "$A" | grep -q "\"deny\""'
arm_as() { CLAUDE_CODE_SESSION_ID=$1 bash -c '. "$PLUGIN/skills/sdlc/lib.sh"; arm_marker factory-A-1.run "$0"' "$A" >/dev/null; }
merge_as() { jq -cn --arg s "$1" --arg d "$2" '{session_id: $s, tool_name: "Bash", tool_input: {command: "gh pr merge 7"}, cwd: $d}' | bash "$PLUGIN/skills/sdlc/guard.sh"; }
rm -f "$SDLC_GUARD_DIR/factory-A-2.run"
arm_as factory-1
check "repo-wide factory marker covers only its own session" 'merge_as factory-1 "$A" | grep -q "\"deny\"" && [ -z "$(merge_as other "$A")" ]'
check "a factory run's own branch stays guarded for every session" 'merge_as other "$WT" | grep -q "\"deny\""'
check "unrelated dir stays silent" '[ -z "$(g "gh pr merge 7 --repo org/a" "$T")" ]'
rm -f "$SDLC_GUARD_DIR"/A-*.denied
bash "$RUN" away on >/dev/null
check "away on arms live runs and shows in state" '[ -f $SDLC_GUARD_DIR/A-1.away ] && [ -f $SDLC_GUARD_DIR/A-2.away ] && [ "$(jq .away $SDLC_FACTORY_HOME/state.json)" = true ] && grep -q "away mode" <<<"$(bash $RUN status)"'
bash "$RUN" away off >/dev/null
check "away off disarms them" '[ ! -f $SDLC_GUARD_DIR/A-1.away ] && [ "$(jq .away $SDLC_FACTORY_HOME/state.json)" = false ]'
bash "$PLUGIN/skills/sdlc/stage.sh" implementing A-1
bash "$PLUGIN/skills/sdlc/stage.sh" implementing B-1
check "stage.sh writes only for a factory run" '[ "$(stage A-1)" = implementing ] && [ "$(stage B-1)" = queued ]'
echo "guard: pushing to a base branch" > "$SDLC_GUARD_DIR/A-2.denied"
export GH_CHECKS="$T/checks.json" GH_PR="$T/pr.json"
pr_is() { echo "{\"state\":\"$1\",\"isDraft\":${2:-false}}" > "$GH_PR"; echo "[{\"bucket\":\"pass\"},{\"bucket\":\"${3:-pass}\"}]" > "$GH_CHECKS"; }
fin() { printf 'SDLC-HANDOFF: {"pr":"https://github.com/org/a/pull/7","ci":"pass",%s"review":{"needs_human":0},"verify":["T3 manual"],"blockers":[]}\n' "$1" | bash "$RUN" finish A-1; }
pr_is OPEN
seed() { mkdir -p "$SDLC_KIT_HOME/ci-sig" "$SDLC_KIT_HOME/patch-id"; echo 1 > "$SDLC_KIT_HOME/ci-sig/org_a-7"; echo x > "$SDLC_KIT_HOME/patch-id/A-1"; }
seed
unmoved='"ticket":{"moved":false,"status":null},' legacy='"jira":"Peer Review",'
check "ready despite ticket.moved false; warning recorded" '[ "$(fin "$unmoved")" = "A-1 ready" ] && grep -q "ticket not moved" <<<"$(run A-1 warnings[0])"'
check "ready clears the run's CI signatures and recorded patch-id" '[ ! -e $SDLC_KIT_HOME/ci-sig/org_a-7 ] && [ ! -e $SDLC_KIT_HOME/patch-id/A-1 ]'
seed
pr_is OPEN true
check "draft PR → needs-you" '[ "$(fin "")" = "A-1 needs-you" ] && [ "$(run A-1 blockers[0].blocker)" = "PR is draft" ]'
check "needs-you keeps CI signatures and patch-id" '[ -s $SDLC_KIT_HOME/ci-sig/org_a-7 ] && [ -s $SDLC_KIT_HOME/patch-id/A-1 ]'
pr_is CLOSED
check "closed PR → cancelled" '[ "$(fin "")" = "A-1 cancelled" ] && [ "$(run A-1 closed_by)" = "PR closed" ]'
echo reporting > "$SDLC_FACTORY_HOME/stage/A-1"
pr_is OPEN false fail
check "failing check → needs-you" '[ "$(fin "")" = "A-1 needs-you" ] && [ "$(run A-1 blockers[0].blocker)" = "CI failing on the PR head" ]'
pr_is OPEN false pending
check "pending check → needs-you" '[ "$(fin "")" = "A-1 needs-you" ] && [ "$(run A-1 blockers[0].blocker)" = "CI still running" ]'
pr_is OPEN
check "legacy jira field parses as ticket, no warning" '[ "$(fin "$legacy")" = "A-1 ready" ] && [ "$(run A-1 ticket.moved)" = true ] && [ "$(run A-1 "warnings | length")" = 0 ]'
check "finish: handoff → ready, markers removed" '[ "$(stage A-1)" = ready ] && [ "$(run A-1 handoff.pr)" = https://github.com/org/a/pull/7 ] && [ ! -f $SDLC_GUARD_DIR/A-1.unattended ]'
out=$(printf 'SDLC: A-2 stopped\nSDLC-HANDOFF: {"pr":"","ci":"none","jira":"In Work","blockers":[]}\n' | bash "$RUN" finish A-2)
check "finish: guard denial → needs-you, kept in logs" '[ "$out" = "A-2 needs-you" ] && [ "$(run A-2 "blockers[0].blocker")" = "guard: pushing to a base branch" ] && [ -f $SDLC_FACTORY_HOME/logs/A-2.denied ] && [ ! -f $SDLC_GUARD_DIR/A-2.denied ]'
true & dead=$!; wait "$dead"
mkdir "$SDLC_FACTORY_HOME/lock" && echo "$dead" > "$SDLC_FACTORY_HOME/lock/pid"
c2=$(SDLC_FACTORY_OWNER=$owner bash "$RUN" claim)
check "lock held by a dead process is taken over" '[ ! -d $SDLC_FACTORY_HOME/lock ]'
check "freed slots refill" '[ "$(cut -f1 <<<"$c2" | tr "\n" " ")" = "B-1 B-2 " ]'
echo "no handoff here" | bash "$RUN" finish B-1 >/dev/null
check "finish: no handoff → needs-you" '[ "$(stage B-1)" = needs-you ]'
kill "$owner" 2>/dev/null; wait "$owner" 2>/dev/null
c3=$(SDLC_FACTORY_OWNER=$$ bash "$RUN" claim)
check "dead owner's run is re-queued and re-claimed" '[ "$c3" = "B-2	$B" ] && [ "$(run B-2 owner)" = $$ ]'
check "retry refuses a live run" '! bash $RUN retry B-2 >/dev/null'
bash "$RUN" cancel B-2 >/dev/null
check "cancel marks cancelled and disarms the guard" '[ "$(stage B-2)" = cancelled ] && [ ! -f $SDLC_GUARD_DIR/B-2.unattended ] && [ ! -f $SDLC_GUARD_DIR/factory-B-2.run ]'
bash "$RUN" retry B-2 >/dev/null
check "retry requeues" '[ "$(stage B-2)" = queued ]'
check "dashboard serves state.json" 'url=$(bash $RUN dashboard) && curl -fs "${url}state.json" | jq -e ".tickets | length == 4" >/dev/null'
check "dashboard does not serve logs" 'url=$(bash $RUN dashboard) && ! curl -fs "${url}logs/A-1.log" >/dev/null && ! curl -fs "${url}queue" >/dev/null'
check "status shows a table" 'bash $RUN status | grep -q "A-1.*ready"'

echo "# the pass"
git -C "$A" update-ref refs/remotes/origin/main main
echo dish > "$WT/plate.txt"
git -C "$WT" add plate.txt && git -C "$WT" -c user.name=t -c user.email=t@t commit -q -m plate
check "pass refuses a report without AT-THE-PASS" '! echo "done" | bash $RUN pass A-2 >/dev/null'
out=$(printf 'AT-THE-PASS: {"key":"A-2","pr":"https://github.com/org/a/pull/8","wt":"%s","base":"main"}\n' "$WT" | bash "$RUN" pass A-2)
check "pass records the files the PR changes" '[ "$(jq -c .files $SDLC_FACTORY_HOME/runs/A-2.json)" = "$(git -C "$WT" diff --name-only origin/main...HEAD | jq -Rnc "[inputs] | unique")" ] && jq -e ".files != []" $SDLC_FACTORY_HOME/runs/A-2.json >/dev/null'
check "pass prints ticket, diff and wt for the expediter" 'grep -q "^diff: .*/expo/A-2.diff$" <<<"$out" && grep -q "^wt: $WT$" <<<"$out"'
check "pass writes the PR diff" 'grep -q "+dish" $SDLC_FACTORY_HOME/expo/A-2.diff'
check "pass falls back when the ticket is unavailable" 'grep -q "unavailable" $SDLC_FACTORY_HOME/expo/A-2.ticket.md'
check "pass sets at-the-pass" '[ "$(stage A-2)" = at-the-pass ] && [ "$(run A-2 pass.base)" = main ]'
cat > "$T/bin/sous" <<'EOF'
#!/bin/sh
[ "$2" = S-1 ] && echo '{"id":"S-1","title":"Plate it","notes":"AC1 hot"}' || exit 1
EOF
chmod +x "$T/bin/sous"
printf 'AT-THE-PASS: {"key":"S-1","pr":"https://github.com/org/a/pull/9","wt":"%s","base":"main"}\n' "$WT" | bash "$RUN" pass S-1 >/dev/null
check "pass writes a local Sous task as the ticket" 'grep -q "^# S-1: Plate it" $SDLC_FACTORY_HOME/expo/S-1.ticket.md && grep -q "AC1 hot" $SDLC_FACTORY_HOME/expo/S-1.ticket.md'
rm "$T/bin/sous"
mkdir -p "$A/.sdlc/tickets"
printf -- '---\ntitle: Plate it\nstatus: in-progress\n---\n\nAC1 hot\n' > "$A/.sdlc/tickets/LOCAL-1.md"
printf 'AT-THE-PASS: {"key":"LOCAL-1","pr":"https://github.com/org/a/pull/10","wt":"%s","base":"main"}\n' "$WT" | bash "$RUN" pass LOCAL-1 >/dev/null
check "pass writes a file ticket from the main checkout as the ticket" 'grep -q "^title: Plate it" $SDLC_FACTORY_HOME/expo/LOCAL-1.ticket.md && grep -q "AC1 hot" $SDLC_FACTORY_HOME/expo/LOCAL-1.ticket.md'
rm -r "$A/.sdlc"
out=$(printf 'Two issues.\nEXPO: {"findings":[{"item":"plate.txt:1 — cold","kind":"defect","why":"w","fix":"f"},{"item":"AC2 untested","kind":"order","why":"w","fix":"f"}]}\n' | bash "$RUN" expo A-2)
check "expo stores findings and moves to fixing-review" '[ "$out" = "A-2 expo: 2 findings" ] && [ "$(stage A-2)" = fixing-review ] && [ "$(run A-2 expo.findings)" = 2 ]'
check "fix-bar prints nothing for a ticket chain never handed over" '[ -z "$(bash $RUN fix-bar A-2)" ] && bash $RUN fix-bar A-2'
bash "$RUN" fix-bar chain A-2 B-10
check "fix-bar remembers exactly the keys chain handed over" '[ "$(bash $RUN fix-bar A-2)" = chain ] && [ "$(bash $RUN fix-bar B-10)" = chain ] && [ -z "$(bash $RUN fix-bar B-1)" ]'
check "expo-take hands findings over once" '[ "$(bash $RUN expo-take A-2 | jq length)" = 2 ] && [ "$(bash $RUN expo-take A-2)" = "[]" ]'
out=$(echo 'EXPO: {"findings":[],"sensitive":[],"error":"grep for the callers of plate() failed twice: AC2 unchecked"}' | bash "$RUN" expo A-2)
check "a search the expediter could not run is not a clean result" 'grep -q "0 findings (grep for the callers of plate() failed twice: AC2 unchecked)" <<<"$out" && run A-2 expo.error | grep -q "AC2 unchecked"'
check "and expo.md tells it to say so" 'grep -qF "is not \"no match\"" $PLUGIN/agents/expo.md'
out=$(echo "lost my place" | bash "$RUN" expo A-2)
check "expo without an EXPO line → 0 findings, error noted" 'grep -q "A-2 expo: 0 findings (expediter ended" <<<"$out"'
check "pass stores the diff's patch-id" '[ "$(cat $SDLC_FACTORY_HOME/expo/A-2.patch)" = "$(bash $PLUGIN/skills/sdlc/patch-id.sh $WT main)" ]'
fin2() { printf 'SDLC-HANDOFF: {"pr":"","ci":"none","jira":"In Work","blockers":[]}\n' | bash "$RUN" finish A-2 >/dev/null; }
fin2
check "unchanged diff → no expo-stale warning" '[ "$(run A-2 "warnings | map(select(startswith(\"expo-stale\"))) | length")" = 0 ]'
echo seasoned >> "$WT/plate.txt"
git -C "$WT" -c user.name=t -c user.email=t@t commit -q -am season
fin2
check "diff changed after the pass → expo-stale warning" '[ "$(run A-2 "warnings | map(select(startswith(\"expo-stale\"))) | length")" = 1 ]'

bash "$RUN" cancel B-2 >/dev/null
bash "$RUN" clear >/dev/null
check "clear archives the finished batch" '[ ! -s $SDLC_FACTORY_HOME/queue ] && [ "$(wc -l < $SDLC_FACTORY_HOME/history.jsonl)" -eq 4 ]'
check "state.json carries history" '[ "$(jq ".history | length" $SDLC_FACTORY_HOME/state.json)" -eq 4 ]'
H2="$T/factory2"
SDLC_FACTORY_HOME=$H2 bash "$RUN" fix-bar chain GH-7
SDLC_FACTORY_HOME=$H2 bash "$RUN" enqueue "GH-7@$A" "A-9@$A" >/dev/null
check "queueing a key again clears the fix bar an earlier chain run left" '[ -z "$(SDLC_FACTORY_HOME=$H2 bash $RUN fix-bar GH-7)" ]'
SDLC_FACTORY_HOME=$H2 bash "$RUN" status >/dev/null
tkt() { jq -r ".tickets[] | select(.key == \"$1\") | .url" "$H2/state.json"; }
check "state.json links GH-<n> to its issue; other keys unlinked" '[ "$(tkt GH-7)" = https://github.com/org/a/issues/7 ] && [ "$(tkt A-9)" = null ]'
SDLC_FACTORY_HOME=$H2 bash "$RUN" enqueue "A-10@$A" "A-11@$A" >/dev/null
SDLC_FACTORY_HOME=$H2 bash "$RUN" cancel A-9 >/dev/null
SDLC_FACTORY_HOME=$H2 bash "$RUN" cancel A-10 >/dev/null
age() { jq '.ended = now - 90000' "$H2/runs/$1.json" > "$H2/runs/$1.tmp" && mv "$H2/runs/$1.tmp" "$H2/runs/$1.json"; }
age A-9
echo needs-you > "$H2/stage/A-11"; echo '{}' > "$H2/runs/A-11.json"; age A-11
SDLC_FACTORY_HOME=$H2 bash "$RUN" status >/dev/null
check "ready/cancelled runs older than a day leave the dashboard for history" \
  '[ "$(jq -r "[.tickets[].key] | join(\" \")" $H2/state.json)" = "GH-7 A-10 A-11" ] && [ "$(jq -r ".history[].key" $H2/state.json)" = A-9 ]'
SDLC_FACTORY_HOME=$H2 bash "$RUN" enqueue "A-12@$A" "A-13@$A" >/dev/null
for k in A-12 A-13; do SDLC_FACTORY_HOME=$H2 bash "$RUN" cancel $k >/dev/null; done
age A-12; age A-13
SDLC_FACTORY_HOME=$H2 bash "$RUN" status >/dev/null 2>&1; SDLC_FACTORY_HOME=$H2 bash "$RUN" status >/dev/null 2>&1
check "several expired runs leave the queue together, once" '! grep -qE "^A-1[23]" $H2/queue && [ "$(grep -cE "\"A-1[23]\"" $H2/history.jsonl)" = 2 ]'
check "an old needs-you run stays queued and retryable" 'SDLC_FACTORY_HOME=$H2 bash $RUN retry A-11 | grep -q "requeued A-11"'

echo "# the lock"
mkdir "$T/locking"
sed -n '/^mtime()/p; /^lock() {/,/^unlock()/p' "$RUN" > "$T/lock.sh"
cat > "$T/holder.sh" <<'EOF'
H="$T/locking"
alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }
sleep() { command sleep 0.002; }
. "$T/lock.sh"
for _ in 1 2 3 4 5; do
  lock
  mkdir "$T/held" 2>/dev/null || echo overlap >> "$T/overlaps"
  rmdir "$T/held" 2>/dev/null
  unlock
done
EOF
export T
holders=(); for _ in $(seq 60); do bash "$T/holder.sh" 2>/dev/null & holders+=($!); done; wait "${holders[@]}"
check "never has two holders at once" '[ ! -e $T/overlaps ]'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
