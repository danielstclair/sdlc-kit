#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
OUTCOME="$PLUGIN/evals/outcome"
RUN="$OUTCOME/run.sh"
CASE=cart-coupon-total
T="$(mktemp -d)"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT

cell() { awk -F'|' -v c="$1" -v a="$2" -v n="$3" '
  function trim(s) { gsub(/^ +| +$/, "", s); return s }
  trim($2) == c && trim($3) == a { print trim($n) }' "$4"; }

unset OUTCOME_UNSAFE_HOST_SCORE OUTCOME_ALLOW_WORKSPACE_ACCEPT

mkdir -p "$T/shim"
cat > "$T/shim/docker" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
case "$1" in
  image) exit "${STUB_IMAGE_RC:-0}" ;;
  create) exit "${STUB_CREATE_RC:-0}" ;;
  cp) exit "${STUB_CP_RC:-0}" ;;
  start) exit "${STUB_RUN_RC:-0}" ;;
  *) exit 0 ;;
esac
STUB
cat > "$T/shim/claude" <<'STUB'
#!/usr/bin/env bash
echo called >> "$STUB_CLAUDE_LOG"
STUB
for tool in git cp diff tar; do
  printf '#!/usr/bin/env bash\necho "%s $PWD $*" >> "$STUB_HOST_LOG"\nexit 99\n' "$tool" > "$T/shim/$tool"
done
chmod +x "$T"/shim/*
export STUB_LOG="$T/docker.log" STUB_HOST_LOG="$T/host.log" STUB_CLAUDE_LOG="$T/claude.log"
: > "$STUB_LOG"; : > "$STUB_HOST_LOG"; : > "$STUB_CLAUDE_LOG"

mk_run() {
  local root="$T/$1"
  mkdir -p "$root/out" "$root/sealed/home/cwd"
  echo secret > "$root/sealed/home/cwd/file"
  jq -cn '{message: {id: "m1", usage: {input_tokens: 5}, content: []}}' > "$root/out/trace.jsonl"
  chmod 000 "$root/sealed"
}
mk_run e-1
mk_run e-2
trace() { echo "$T/$1/out/trace.jsonl"; }
mkjson() { jq -n --arg case "$1" --arg a "$(trace e-1)" --arg b "$(trace e-2)" \
  '{cases: [{name: $case, arms: {with: [{tracePath: $a}, {tracePath: $b}]}}]}' > "$2"; }
mkjson "$CASE" "$T/cart.json"
mkjson ghost "$T/ghost.json"

export PATH="$T/shim:$PATH"
export OUTCOME_DOCKER="$T/shim/docker"
image="sdlc-kit-outcome-sandbox:$(cksum < "$OUTCOME/sandbox/Dockerfile" | cut -d' ' -f1)"

OUTCOME_DOCKER=/nonexistent/docker bash "$RUN" score "$T/cart.json" "$T/none.md" >"$T/o" 2>"$T/e"
rc=$?
check "no docker: score refuses, names docker and the override, writes nothing" '[ $rc -ne 0 ] && grep -q docker $T/e && grep -q OUTCOME_UNSAFE_HOST_SCORE $T/e && [ ! -e $T/none.md ]'

STUB_IMAGE_RC=1 bash "$RUN" score "$T/cart.json" "$T/none.md" >"$T/o" 2>"$T/e"
rc=$?
check "image missing: score refuses and points at sandbox-build" '[ $rc -ne 0 ] && grep -q sandbox-build $T/e && [ ! -e $T/none.md ]'

STUB_IMAGE_RC=1 bash "$RUN" run >"$T/o" 2>"$T/e"
check "run checks the sandbox image before spending anything" '[ $? -ne 0 ] && grep -q sandbox-build $T/e && [ ! -s $STUB_CLAUDE_LOG ]'

STUB_CREATE_RC=1 bash "$RUN" run >"$T/o" 2>"$T/e"
check "run probes that docker can receive files before spending anything" '[ $? -ne 0 ] && grep -q "copy files" $T/e && [ ! -s $STUB_CLAUDE_LOG ]'

: > "$STUB_LOG"
STUB_RUN_RC=0 bash "$RUN" score "$T/cart.json" "$T/pass.md" >/dev/null 2>&1
check "container exit 0 is a pass" '[ "$(cell $CASE with 5 $T/pass.md)" = "2/2" ]'
verbs="$(awk '{print $1}' "$STUB_LOG" | paste -sd' ' -)"
check "each run is create, three cp, start, rm in that order" '[ "$verbs" = "image create cp cp cp start rm create cp cp cp start rm" ]'
name="$(awk '$1 == "create" {print $3; exit}' "$STUB_LOG")"
createline="$(grep '^create ' "$STUB_LOG" | head -1)"
for flag in "--network none" "--read-only" "--tmpfs /tmp:rw,exec,nosuid,size=256m" "--tmpfs /work:rw,exec,nosuid,size=512m" \
  "--cap-drop ALL" "--security-opt no-new-privileges" "--pids-limit 256" "--memory 1g" "--cpus 1" "-v /ws" "-v /scripts" \
  "$image /scripts/score.sh"; do
  check "docker create has: $flag" 'grep -qF -- "$flag" <<<"$createline"'
done
check "no host path is bind-mounted" '[ "$(grep -o -- "-v [^ ]*" <<<"$createline" | grep -vcE -- "-v /(ws|scripts)$")" = 0 ]'
check "no privileged or host-network escape hatches" '! grep -qE -- "--privileged|--network host|--pid host|docker.sock|--cap-add" <<<"$createline"'
check "the workspace and both scripts are copied in" 'grep -qF -- "cp $T/e-1/sealed/home/cwd/. $name:/ws" $STUB_LOG && grep -qF -- "cp $OUTCOME/$CASE/accept.sh $name:/scripts/accept.sh" $STUB_LOG && grep -qF -- "cp $OUTCOME/sandbox/score.sh $name:/scripts/score.sh" $STUB_LOG'
check "start attaches and the container and its volumes are removed" 'grep -qx "start -a $name" $STUB_LOG && grep -qx "rm -f -v $name" $STUB_LOG'
check "the host never ran git, cp, diff or tar" '[ ! -s $STUB_HOST_LOG ]'

for code in 1 137 143; do
  STUB_RUN_RC=$code bash "$RUN" score "$T/cart.json" "$T/fail.md" >"$T/o" 2>"$T/e"
  check "container exit $code is a failed run, not a sandbox error" '[ "$(cell $CASE with 5 $T/fail.md)" = "0/2" ] && ! grep -q "sandbox error" $T/e && ! grep -q "Sandbox errors" $T/fail.md'
done

for code in 3 125 126 127; do
  STUB_RUN_RC=$code bash "$RUN" score "$T/cart.json" "$T/err.md" >"$T/o" 2>"$T/e"
  check "container exit $code is a sandbox error, warned and marked" '[ "$(cell $CASE with 5 $T/err.md)" = "0/2 (2 sandbox errors)" ] && grep -q "sandbox error scoring" $T/e && grep -q "Sandbox errors" $T/err.md'
done

for var in STUB_CREATE_RC STUB_CP_RC; do
  : > "$STUB_LOG"
  env "$var=1" bash "$RUN" score "$T/cart.json" "$T/err.md" >"$T/o" 2>"$T/e"
  check "$var failing is a sandbox error and still removes the container" '[ "$(cell $CASE with 5 $T/err.md)" = "0/2 (2 sandbox errors)" ] && [ "$(grep -c "^rm -f -v" $STUB_LOG)" = 2 ] && ! grep -q "^start" $STUB_LOG'
done

: > "$STUB_LOG"
bash "$RUN" score "$T/ghost.json" "$T/ghost.md" >/dev/null 2>&1
check "a case with no host-side accept.sh fails without starting a container" '[ "$(cell ghost with 5 $T/ghost.md)" = "0/2" ] && ! grep -q "^create" $STUB_LOG'

: > "$STUB_LOG"
mkdir -p "$T/real-cwd"
rm -rf "$T/e-1/sealed" 2>/dev/null || { chmod -R u+rwx "$T/e-1/sealed"; rm -rf "$T/e-1/sealed"; }
mkdir -p "$T/e-1/sealed/home"
ln -s "$T/real-cwd" "$T/e-1/sealed/home/cwd"
bash "$RUN" score "$T/cart.json" "$T/link.md" >/dev/null 2>&1
check "a symlinked workspace is refused before any docker call" '[ "$(grep -c "^create" $STUB_LOG)" = 1 ] && ! grep -qF -- "$T/real-cwd" $STUB_LOG && ! grep -qF -- "$T/e-1" $STUB_LOG && [ "$(cell $CASE with 5 $T/link.md)" = "1/2" ]'

mv "$T/e-2/out/trace.jsonl" "$T/real-trace"
ln -s "$T/real-trace" "$T/e-2/out/trace.jsonl"
bash "$RUN" score "$T/cart.json" "$T/trace.md" >/dev/null 2>&1
check "a symlinked trace is not read" '[ "$(cell $CASE with 6 $T/trace.md)" = 5 ]'

check "the host still never ran git, cp, diff or tar" '[ ! -s $STUB_HOST_LOG ]'

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
