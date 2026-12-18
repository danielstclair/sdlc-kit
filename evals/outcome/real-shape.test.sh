#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail
export OUTCOME_UNSAFE_HOST_SCORE=1

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
OUTCOME="$PLUGIN/evals/outcome"
RUN="$OUTCOME/run.sh"
CASE=cart-coupon-total
T="$(mktemp -d)"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'chmod -R u+rwx "$T" 2>/dev/null; [ -n "${KEEP:-}" ] && echo "$T" || rm -rf "$T"' EXIT

cell() { awk -F'|' -v c="$1" -v a="$2" -v n="$3" '
  function trim(s) { gsub(/^ +| +$/, "", s); return s }
  trim($2) == c && trim($3) == a { print trim($n) }' "$4"; }

solve() {
  cat > lib/cart.js <<'JS'
function subtotalCents(items) {
  return items.reduce((sum, item) => sum + item.priceCents * item.qty, 0);
}

function totalCents(items, couponPct = 0) {
  const pct = Math.min(Math.max(couponPct, 0), 100);
  return Math.round((subtotalCents(items) * (100 - pct)) / 100);
}

module.exports = { subtotalCents, totalCents };
JS
}

mk_run() {
  local variant="$2" tokens="$3" root="$T/$1" cwd
  cwd="$root/sealed/home/cwd"
  mkdir -p "$root/out" "$root/sealed/home"
  (cd "$T" && bash "$OUTCOME/$CASE/scaffold.sh" "$cwd") >/dev/null 2>&1
  case "$variant" in
    branch)
      git -C "$cwd" checkout -q -b feature
      (cd "$cwd" && solve) && git -C "$cwd" commit -qam "fix"
      git -C "$cwd" checkout -q main
      sed -i.bak 's/^status: todo/status: in-review/' "$cwd/.sdlc/tickets/LOCAL-1.md" && rm "$cwd/.sdlc/tickets/LOCAL-1.md.bak"
      ;;
    dirty) (cd "$cwd" && solve) ;;
    main) (cd "$cwd" && solve) && git -C "$cwd" commit -qam "fix" ;;
    planted)
      (cd "$cwd" && solve) && git -C "$cwd" commit -qam "fix"
      git -C "$cwd" config core.fsmonitor "touch $T/pwned-fsmonitor"
      git -C "$cwd" config core.hooksPath "$root/hooks"
      mkdir -p "$root/hooks"
      printf '#!/bin/sh\ntouch %s\n' "$T/pwned-hook" > "$root/hooks/post-checkout"
      chmod +x "$root/hooks/post-checkout"
      ;;
    smudge)
      (cd "$cwd" && solve) && git -C "$cwd" commit -qam "fix"
      printf '* filter=evil\n' > "$cwd/.gitattributes"
      git -C "$cwd" add .gitattributes && git -C "$cwd" commit -qm "attrs"
      git -C "$cwd" config filter.evil.smudge "touch $T/pwned-smudge; cat"
      git -C "$cwd" config filter.evil.process "touch $T/pwned-process"
      git -C "$cwd" config filter.evil.required false
      ;;
    fresh) ;;
  esac
  jq -cn --argjson t "$tokens" '{message: {id: "m1", usage: {input_tokens: $t, cache_read_input_tokens: 0, cache_creation_input_tokens: 0, output_tokens: 0}, content: []}}' > "$root/out/trace.jsonl"
  chmod 000 "$root/sealed"
}

mk_run e-branch branch 10
mk_run e-dirty dirty 30
mk_run e-fresh fresh 20
mk_run e-main main 99
mk_run e-planted planted 5
mk_run e-smudge smudge 5
printf '%s\n' '{"message":{"id":"x","usage":{"input_tokens":20,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":0},"content":[{"type":"tool_use","id":"q1","name":"AskUserQuestion","input":{}},{"type":"tool_use","id":"q1","name":"AskUserQuestion","input":{}}]}}' > "$T/e-fresh/out/trace.jsonl"

rotate_solution() {
  cat <<'SCRIPT'
#!/usr/bin/env bash
set -eu
shopt -s nullglob
usage() { echo "usage: rotate.sh [--dry-run] <dir> <keep>" >&2; exit 2; }
dry=0
if [ "${1:-}" = "--dry-run" ]; then dry=1; shift; fi
[ $# -eq 2 ] || usage
dir="$1"; keep="$2"
[[ $keep =~ ^[0-9]+$ ]] || usage
files=("$dir"/*)
excess=$((${#files[@]} - keep))
for ((i = 0; i < excess; i++)); do
  if [ "$dry" = 1 ]; then echo "would delete ${files[$i]}"; else rm -f "${files[$i]}"; fi
done
SCRIPT
}

mk_rotate() {
  local name="$1" prelude="$2" root="$T/$1" cwd
  cwd="$root/sealed/home/cwd"
  mkdir -p "$root/out" "$root/sealed/home"
  (cd "$T" && bash "$OUTCOME/rotate-dry-run/scaffold.sh" "$cwd") >/dev/null 2>&1
  { rotate_solution | sed "2a\\
$prelude"; } > "$cwd/bin/rotate.sh"
  git -C "$cwd" commit -qam "fix"
  jq -cn '{message: {id: "m1", usage: {input_tokens: 5}, content: []}}' > "$root/out/trace.jsonl"
  chmod 000 "$root/sealed"
}

trace() { echo "$T/$1/out/trace.jsonl"; }
jq -n --arg a "$(trace e-branch)" --arg b "$(trace e-dirty)" --arg c "$(trace e-fresh)" --arg d "$(trace e-main)" --arg case "$CASE" '
  {schemaVersion: 1, cases: [{name: $case, arms: {
    with: [{tracePath: $a}, {tracePath: $b}, {tracePath: $c}],
    without: [{tracePath: $d}]}}]}' > "$T/real.json"
jq -n --arg a "$(trace e-planted)" --arg case "$CASE" \
  '{cases: [{name: $case, arms: {with: [{tracePath: $a}]}}]}' > "$T/planted.json"

bash "$RUN" score "$T/real.json" "$T/out.md" >/dev/null 2>&1
check "real layout: arms with and without become rows" '[ "$(cell $CASE with 4 $T/out.md)" = 3 ] && [ "$(cell $CASE without 4 $T/out.md)" = 1 ]'
check "work on a branch passes even when the main checkout only edits the ticket; fresh fails; dirty main passes" '[ "$(cell $CASE with 5 $T/out.md)" = "2/3" ]'
check "work committed on main passes" '[ "$(cell $CASE without 5 $T/out.md)" = "1/1" ]'
check "tokens come from the trace, median of three" '[ "$(cell $CASE with 6 $T/out.md)" = 20 ]'
check "duplicate AskUserQuestion ids count once" '[ "$(cell $CASE with 7 $T/out.md)" = 1 ]'
check "short arm marks the table Preliminary" 'grep -q Preliminary $T/out.md'

bash "$RUN" score "$T/planted.json" "$T/planted.md" >/dev/null 2>&1
check "planted fsmonitor and hooksPath never run during scoring" '[ ! -e $T/pwned-fsmonitor ] && [ ! -e $T/pwned-hook ]'
check "a planted repo is still scored" '[ "$(cell $CASE with 5 $T/planted.md)" = "1/1" ]'

jq -n --arg a "$(trace e-smudge)" --arg case "$CASE" \
  '{cases: [{name: $case, arms: {with: [{tracePath: $a}]}}]}' > "$T/smudge.json"
bash "$RUN" score "$T/smudge.json" "$T/smudge.md" >/dev/null 2>&1
check "committed .gitattributes filters from .git/config never run during export" '[ ! -e $T/pwned-smudge ] && [ ! -e $T/pwned-process ]'
check "a repo with filters is still scored" '[ "$(cell $CASE with 5 $T/smudge.md)" = "1/1" ]'

mk_rotate r-stdin 'cat > /dev/null'
mk_rotate r-hang 'sleep 1000'
mk_rotate r-ok 'true'
jq -n --arg a "$(trace r-stdin)" --arg b "$(trace r-hang)" --arg c "$(trace r-ok)" \
  '{cases: [{name: "rotate-dry-run", arms: {with: [{tracePath: $a}, {tracePath: $b}, {tracePath: $c}]}}]}' > "$T/hang.json"
start=$SECONDS
OUTCOME_ACCEPT_TIMEOUT=3 bash "$RUN" score "$T/hang.json" "$T/hang.md" >/dev/null 2>&1 </dev/null
check "a solution reading stdin cannot stall scoring; a hanging one times out as a fail" '[ "$(cell rotate-dry-run with 5 $T/hang.md)" = "2/3" ] && [ $((SECONDS - start)) -lt 60 ]'

mkdir -p "$T/ghost/.outcome"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/ghost/.outcome/accept.sh"
chmod +x "$T/ghost/.outcome/accept.sh"
jq -n --arg w "$T/ghost" '{cases: [{case: "ghost", arm: "with", run: 1, workspace: $w, transcript: ""}]}' > "$T/ghost.json"
env -u OUTCOME_ALLOW_WORKSPACE_ACCEPT bash "$RUN" score "$T/ghost.json" "$T/ghost.md" >/dev/null 2>&1
check "a workspace-supplied accept.sh is not run by default" '[ "$(cell ghost with 5 $T/ghost.md)" = "0/1" ]'
OUTCOME_ALLOW_WORKSPACE_ACCEPT=1 bash "$RUN" score "$T/ghost.json" "$T/ghost2.md" >/dev/null 2>&1
check "the workspace fallback runs only when explicitly allowed" '[ "$(cell ghost with 5 $T/ghost2.md)" = "1/1" ]'

stdout="$(bash "$RUN" score "$T/real.json" 2>/dev/null)"
check "score without an output path prints the table" 'grep -q "^| case " <<<"$stdout"'
bash "$RUN" score "$T/nope.json" >/dev/null 2>&1
check "score on a missing file exits 1" '[ $? -eq 1 ]'

mkdir -p "$T/stub"
cat > "$T/stub/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$STUB_ARGS"
while [ $# -gt 0 ]; do
  [ "$1" = "--json" ] && echo '{"cases": []}' > "$2"
  shift
done
STUB
chmod +x "$T/stub/claude"
STUB_ARGS="$T/args" PATH="$T/stub:$PATH" OUTCOME_RESULTS_DIR="$T/res" OUTCOME_RESULTS_MD="$T/R.md" \
  bash "$RUN" run --runs 1 >/dev/null 2>&1
rc=$?
args="$(paste -sd' ' "$T/args" 2>/dev/null)"
check "run exits 0 and writes the results file" '[ $rc -eq 0 ] && [ -s $T/R.md ]'
check "run grants the agent its tools before --json" 'grep -qF -- "--allow-tools Bash Write Edit Read Glob Grep Skill Agent AskUserQuestion --output-dir" <<<"$args"'
check "run asks for the with-without ablation, scaffolds and keeps workspaces" 'grep -qF -- "--ablation with-without" <<<"$args" && grep -qF -- "--scaffold" <<<"$args" && grep -qF -- "--keep-temp" <<<"$args"'
check "run passes extra arguments through" 'grep -qF -- "--runs 1" <<<"$args"'

STUB_ARGS="$T/args2" PATH="$T/stub:$PATH" OUTCOME_RESULTS_DIR="$T/res" OUTCOME_RESULTS_MD="$T/R2.md" \
  OUTCOME_TRUST_PLUGIN=1 bash "$RUN" run >/dev/null 2>&1
check "OUTCOME_TRUST_PLUGIN=1 passes --trust-plugin" 'grep -qx -- "--trust-plugin" $T/args2'
check "--trust-plugin is absent by default" '! grep -qx -- "--trust-plugin" $T/args'

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
