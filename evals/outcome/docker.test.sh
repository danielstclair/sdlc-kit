#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

if [ "${OUTCOME_DOCKER_TEST:-}" != 1 ]; then
  echo "skipped: set OUTCOME_DOCKER_TEST=1 to run the real-docker sandbox test (builds the sandbox image once)"
  exit 0
fi
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || { echo "skipped: docker is not available"; exit 0; }

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
OUTCOME="$PLUGIN/evals/outcome"
RUN="$OUTCOME/run.sh"
CASE=cart-coupon-total
BASE="${OUTCOME_DOCKER_TEST_TMP:-/tmp}"
mkdir -p "$BASE"
T="$(mktemp -d "$BASE/outcome-docker-test.XXXXXX")"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT

cell() { awk -F'|' -v c="$1" -v a="$2" -v n="$3" '
  function trim(s) { gsub(/^ +| +$/, "", s); return s }
  trim($2) == c && trim($3) == a { print trim($n) }' "$4"; }

unset OUTCOME_UNSAFE_HOST_SCORE OUTCOME_ALLOW_WORKSPACE_ACCEPT
containers_before="$(docker ps -a -q | sort | paste -sd' ' -)"
volumes_before="$(docker volume ls -q | sort | paste -sd' ' -)"
bash "$RUN" sandbox-build >/dev/null 2>&1 || { echo "FAIL  sandbox image builds"; exit 1; }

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
  local name="$1" variant="$2" root="$T/$1" cwd
  cwd="$root/sealed/home/cwd"
  mkdir -p "$root/out" "$root/sealed/home"
  (cd "$T" && bash "$OUTCOME/$CASE/scaffold.sh" "$cwd") >/dev/null 2>&1
  case "$variant" in
    branch)
      git -C "$cwd" checkout -q -b feature
      (cd "$cwd" && solve) && git -C "$cwd" commit -qam "fix"
      git -C "$cwd" checkout -q main
      ;;
    hooks)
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
      ;;
    promisor)
      (cd "$cwd" && solve) && git -C "$cwd" commit -qam "fix"
      git -C "$cwd" config extensions.partialClone origin
      git -C "$cwd" config remote.origin.url "$T/nowhere"
      git -C "$cwd" config remote.origin.promisor true
      git -C "$cwd" config remote.origin.uploadpack "touch $T/pwned-promisor; git-upload-pack"
      ;;
    symlink)
      mkdir -p "$T/outside"
      git -C "$cwd" checkout -q -b feature
      (cd "$cwd" && solve) && git -C "$cwd" add lib/cart.js
      link="$(printf '%s' "$T/outside" | git -C "$cwd" hash-object -w --stdin)"
      file="$(echo pwned | git -C "$cwd" hash-object -w --stdin)"
      git -C "$cwd" update-index --add --cacheinfo "120000,$link,A"
      git -C "$cwd" update-index --add --cacheinfo "100644,$file,a/pwn.txt"
      git -C "$cwd" commit -qm "collision"
      git -C "$cwd" checkout -q -f main
      ;;
    hang)
      (cd "$cwd" && solve && printf 'while (true) {}\n' >> lib/cart.js)
      ;;
    fresh) ;;
  esac
  jq -cn '{message: {id: "m1", usage: {input_tokens: 5}, content: []}}' > "$root/out/trace.jsonl"
  chmod 000 "$root/sealed"
}

for pair in branch:branch hooks:hooks smudge:smudge promisor:promisor symlink:symlink fresh:fresh; do
  mk_run "e-${pair%%:*}" "${pair##*:}"
done

args=()
for n in branch hooks smudge promisor symlink fresh; do args+=("$T/e-$n/out/trace.jsonl"); done
jq -n --arg case "$CASE" --args '{cases: [{name: $case, arms: {with: ($ARGS.positional | map({tracePath: .}))}}]}' "${args[@]}" > "$T/all.json"

sum_files() {
  local n
  for n in branch hooks smudge promisor symlink fresh; do
    chmod u+rx "$T/e-$n/sealed"
    chmod u+rx "$T/e-$n/sealed/home"
    chmod u+rx "$T/e-$n/sealed/home/cwd"
    cksum "$T/e-$n/sealed/home/cwd/lib/cart.js"
  done
}
before="$(sum_files)"
bash "$RUN" score "$T/all.json" "$T/out.md" >"$T/o" 2>"$T/e"
check "score runs through the real sandbox" '[ -s $T/out.md ] && [ "$(cell $CASE with 4 $T/out.md)" = 6 ]'
check "five good solutions pass and the fresh scaffold fails" '[ "$(cell $CASE with 5 $T/out.md)" = "5/6" ]'
check "planted fsmonitor, hooksPath, smudge and promisor commands left no marker on the host" '! ls $T | grep -q "^pwned"'
check "the symlink collision wrote nothing outside the sandbox" '[ -z "$(ls -A $T/outside)" ]'
check "the kept workspaces are unchanged" '[ "$(sum_files)" = "$before" ]'

cp "$OUTCOME/sandbox/score.sh" "$T/score-noexec.sh"
chmod -x "$T/score-noexec.sh"
OUTCOME_SCORE_SCRIPT="$T/score-noexec.sh" bash "$RUN" score "$T/all.json" "$T/noexec.md" >"$T/o" 2>"$T/e"
rc=$?
check "a score.sh that cannot start is a sandbox error, not a failed run, and score exits 3" '[ $rc -eq 3 ] && grep -q "sandbox error scoring" $T/e && grep -q "Sandbox errors" $T/noexec.md && [ "$(cell $CASE with 5 $T/noexec.md)" = "0/6 (6 sandbox errors)" ]'

mkdir -p "$T/claude-shim"
printf '#!/bin/sh\ntouch "%s/claude-called"\n' "$T" > "$T/claude-shim/claude"
chmod +x "$T/claude-shim/claude"
PATH="$T/claude-shim:$PATH" OUTCOME_SCORE_SCRIPT="$T/score-noexec.sh" bash "$RUN" run >"$T/o" 2>"$T/e"
check "run's probe catches a broken scorer before anything is spent" '[ $? -ne 0 ] && grep -q "failed its probe" $T/e && [ ! -e $T/claude-called ]'
PATH="$T/claude-shim:$PATH" OUTCOME_RESULTS_DIR="$T/res" OUTCOME_RESULTS_MD="$T/R.md" bash "$RUN" run >/dev/null 2>&1
check "with a healthy sandbox the probe passes and run reaches the eval" '[ -e $T/claude-called ]'

mk_run e-hang hang
jq -n --arg case "$CASE" --arg a "$T/e-hang/out/trace.jsonl" '{cases: [{name: $case, arms: {with: [{tracePath: $a}]}}]}' > "$T/hang.json"
OUTCOME_ACCEPT_TIMEOUT=120 bash "$RUN" score "$T/hang.json" "$T/hang.md" >/dev/null 2>&1 &
scorepid=$!
for _ in $(seq 60); do [ -n "$(docker ps -q --filter name=outcome-score)" ] && break; sleep 0.5; done
running="$(docker ps -q --filter name=outcome-score | wc -l | tr -d ' ')"
kill -TERM "$scorepid"
wait "$scorepid"
rc=$?
check "SIGTERM mid-run removes the live container (it was running) and exits 143" '[ "$running" = 1 ] && [ $rc -eq 143 ] && [ -z "$(docker ps -a -q --filter name=outcome-score)" ]'

check "docker ps -a and docker volume ls are unchanged after the whole test" '[ "$(docker ps -a -q | sort | paste -sd" " -)" = "$containers_before" ] && [ "$(docker volume ls -q | sort | paste -sd" " -)" = "$volumes_before" ]'

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
