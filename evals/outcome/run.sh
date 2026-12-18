#!/usr/bin/env bash
set -uo pipefail
shopt -s nullglob

OUTCOME="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$OUTCOME/../.." && pwd)"
CHAIN_RUN="$PLUGIN/skills/sdlc/chain/run.sh"
FIELD_SEP=$'\x1f'
MIN_RUNS=3

usage() {
  echo "usage: run.sh cases
       run.sh run [claude plugin eval options...]
       run.sh score <eval-result.json> [results.md]
       run.sh sandbox-build" >&2
  exit 2
}

list_cases() {
  local dir
  for dir in "$OUTCOME"/*/; do
    { [ -f "$dir/prompt.md" ] || [ -f "$dir/case.yaml" ]; } && basename "$dir"
  done | LC_ALL=C sort
}

run_entries() {
  jq -c '
    .cases[]
    | if has("arms") then
        .name as $case
        | .arms | to_entries[] | .key as $arm
        | .value | to_entries[]
        | {case: $case, arm: $arm, run: (.key + 1),
           workspace: (.value.workspace // .value.workDir // null),
           transcript: (.value.tracePath // .value.transcript // null)}
      else . end' "$1"
}

workspace_of() {
  local trace="$1" root path
  root="$(dirname "$(dirname "$trace")")"
  if [ -d "$root/sealed" ]; then
    for path in "$root/sealed" "$root/sealed/home" "$root/sealed/home/cwd"; do
      [ -L "$path" ] && return 1
      chmod u+rx "$path" 2>/dev/null
    done
    [ -d "$root/sealed/home/cwd" ] && echo "$root/sealed/home/cwd"
    return 0
  fi
  [ "${OUTCOME_UNSAFE_HOST_SCORE:-}" = 1 ] || return 0
  local hit
  hit="$(find "$root" -maxdepth 3 -path '*/.outcome/accept.sh' 2>/dev/null | head -1)"
  [ -n "$hit" ] && dirname "$(dirname "$hit")"
  return 0
}

isolated_git() {
  local ws="$1"; shift
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git -C "$ws" -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"
}

branch_beyond() {
  local ws="$1" base="$2" ref
  while read -r ref; do
    [ "$(isolated_git "$ws" rev-parse "$ref")" = "$base" ] && continue
    isolated_git "$ws" merge-base --is-ancestor "$base" "$ref" && { echo "$ref"; return 0; }
  done < <(isolated_git "$ws" for-each-ref --sort=-committerdate --format='%(refname)' refs/heads)
  return 1
}

copy_tree() {
  cp -R "$1"/. "$2"/ && rm -rf "$2/.git"
}

export_ref() {
  local ws="$1" ref="$2" dest="$3" entry meta path mode type sha
  while IFS= read -r -d '' entry; do
    meta="${entry%%$'\t'*}"
    path="${entry#*$'\t'}"
    read -r mode type sha <<<"$meta"
    [ "$type" = blob ] || continue
    case "/$path/" in */../* | */.git/* | //*) continue ;; esac
    mkdir -p "$dest/$(dirname "$path")"
    if [ "$mode" = 120000 ]; then
      ln -s "$(isolated_git "$ws" cat-file blob "$sha")" "$dest/$path"
    else
      isolated_git "$ws" cat-file blob "$sha" > "$dest/$path"
      [ "$mode" = 100755 ] && chmod +x "$dest/$path"
    fi
  done < <(isolated_git "$ws" ls-tree -r -z "$ref")
  return 0
}

working_tree_changed() {
  local ws="$1" base="$2" pristine unchanged
  pristine="$(mktemp -d)"
  export_ref "$ws" "$base" "$pristine"
  diff -rq -x .git -x .sdlc -x .claude "$pristine" "$ws" >/dev/null 2>&1
  unchanged=$?
  rm -rf "$pristine"
  [ "$unchanged" -ne 0 ]
}

materialize() {
  local ws="$1" dest="$2" base head ref
  if ! head="$(isolated_git "$ws" rev-parse --verify -q HEAD 2>/dev/null)"; then
    copy_tree "$ws" "$dest"
    return
  fi
  base="$(isolated_git "$ws" rev-list --max-parents=0 HEAD | tail -1)"
  if [ "$head" != "$base" ]; then
    ref="$head"
  elif ref="$(branch_beyond "$ws" "$base")"; then
    :
  elif working_tree_changed "$ws" "$base"; then
    copy_tree "$ws" "$dest"
    return
  else
    ref="$base"
  fi
  export_ref "$ws" "$ref" "$dest"
}

BOUNDED_PERL='
    my $limit = shift;
    setpgrp(0, 0);
    my $pid = fork;
    exit 127 unless defined $pid;
    if (!$pid) { exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill "KILL", -$$ };
    alarm $limit;
    waitpid($pid, 0);
    my $status = $?;
    exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
  '

accepted_on_host() {
  local case="$1" ws="$2" scratch script rc=1
  [ -d "$ws" ] || return 1
  scratch="$(mktemp -d)"
  mkdir "$scratch/ws" "$scratch/home"
  materialize "$ws" "$scratch/ws"
  script="$OUTCOME/$case/accept.sh"
  if [ ! -f "$script" ] && [ "${OUTCOME_ALLOW_WORKSPACE_ACCEPT:-}" = 1 ]; then
    script="$scratch/ws/.outcome/accept.sh"
  fi
  if [ -x "$script" ]; then
    (cd "$scratch/ws" && env -i PATH="$PATH" HOME="$scratch/home" TMPDIR="$scratch/home" \
      perl -e "$BOUNDED_PERL" "${OUTCOME_ACCEPT_TIMEOUT:-300}" "$script" "$scratch/ws" </dev/null >/dev/null 2>&1) 2>/dev/null
    rc=$?
  fi
  rm -rf "$scratch"
  return $rc
}

DOCKER="${OUTCOME_DOCKER:-docker}"
SCORE_SH="${OUTCOME_SCORE_SCRIPT:-$OUTCOME/sandbox/score.sh}"
ACCEPT_REJECTED=10
ACTIVE_CONTAINER=""
ACTIVE_CHILD=""
ACTIVE_EVAL=""

sandbox_image() {
  echo "sdlc-kit-outcome-sandbox:$(cksum < "$OUTCOME/sandbox/Dockerfile" | cut -d' ' -f1)"
}

release_container() {
  [ -n "$ACTIVE_CHILD" ] && kill -TERM -- "-$ACTIVE_CHILD" "$ACTIVE_CHILD" 2>/dev/null
  ACTIVE_CHILD=""
  [ -n "$ACTIVE_CONTAINER" ] && "$DOCKER" rm -f -v "$ACTIVE_CONTAINER" >/dev/null 2>&1
  ACTIVE_CONTAINER=""
  return 0
}

trap release_container EXIT

guard_signals() {
  trap 'release_container; exit 129' HUP
  trap 'release_container; exit 130' INT
  trap 'release_container; exit 143' TERM
}

unguard_signals() {
  trap - HUP INT TERM
}

require_sandbox() {
  if [ "${OUTCOME_UNSAFE_HOST_SCORE:-}" = 1 ]; then
    echo "run.sh: WARNING: OUTCOME_UNSAFE_HOST_SCORE=1 scores on this host, outside the sandbox: agent-written code runs here. Use only on a throwaway machine." >&2
    return 0
  fi
  command -v "$DOCKER" >/dev/null 2>&1 || {
    echo "run.sh: scoring runs agent-written code and needs docker; none found. Install docker, or set OUTCOME_UNSAFE_HOST_SCORE=1 to score on this host (dangerous)." >&2
    exit 1
  }
  "$DOCKER" image inspect "$(sandbox_image)" >/dev/null 2>&1 || {
    "$DOCKER" info >/dev/null 2>&1 || { echo "run.sh: docker is unavailable (is the daemon running?)" >&2; exit 1; }
    echo "run.sh: sandbox image $(sandbox_image) is missing; run 'run.sh sandbox-build' once (needs network)." >&2
    exit 1
  }
}

sandbox_build() {
  command -v "$DOCKER" >/dev/null 2>&1 || { echo "run.sh: docker not found" >&2; exit 1; }
  "$DOCKER" build -t "$(sandbox_image)" "$OUTCOME/sandbox"
}

sandbox_flags() {
  printf '%s\n' --network none --read-only \
    --tmpfs /tmp:rw,exec,nosuid,size=256m --tmpfs /work:rw,exec,nosuid,size=512m \
    --cap-drop ALL --security-opt no-new-privileges --pids-limit 256 --memory 1g --cpus 1 \
    --user "$(id -u):$(id -g)" -e OUTCOME_ACCEPT_TIMEOUT="${OUTCOME_ACCEPT_TIMEOUT:-300}" \
    -v /ws -v /scripts
}

bounded() {
  local limit="$1"; shift
  perl -e "$BOUNDED_PERL" "$limit" "$@"
}

SANDBOX_DETAIL=""

docker_step() {
  local out
  out="$("$@" 2>&1 >/dev/null)" && return 0
  SANDBOX_DETAIL="$(printf '%s' "$out" | tail -n 1 | tr -cd '[:print:]' | cut -c1-200)"
  return 1
}

sandbox_stage() {
  local name="$1" ws="$2" accept="$3" flags=() flag
  while IFS= read -r flag; do flags+=("$flag"); done < <(sandbox_flags)
  docker_step "$DOCKER" create --name "$name" "${flags[@]}" "$(sandbox_image)" /scripts/score.sh || return 1
  docker_step bounded 120 "$DOCKER" cp "$ws/." "$name:/ws" || return 1
  docker_step bounded 120 "$DOCKER" cp "$accept" "$name:/scripts/accept.sh" || return 1
  docker_step bounded 120 "$DOCKER" cp "$SCORE_SH" "$name:/scripts/score.sh"
}

sandbox_exec() {
  local ws="$1" accept="$2" limit
  limit="${OUTCOME_ACCEPT_TIMEOUT:-300}"
  ACTIVE_CONTAINER="outcome-score-$$-$RANDOM"
  SANDBOX_RC=125
  SANDBOX_DETAIL=""
  guard_signals
  if sandbox_stage "$ACTIVE_CONTAINER" "$ws" "$accept"; then
    bounded "${OUTCOME_DOCKER_TIMEOUT:-$((limit + 120))}" "$DOCKER" start -a "$ACTIVE_CONTAINER" </dev/null >/dev/null 2>&1 &
    ACTIVE_CHILD=$!
    wait "$ACTIVE_CHILD"
    SANDBOX_RC=$?
    ACTIVE_CHILD=""
  fi
  release_container
  unguard_signals
}

verdict_of() {
  case "$1" in
    0) return 0 ;;
    "$ACCEPT_REJECTED" | 124 | 137 | 143) return 1 ;;
    *) return 2 ;;
  esac
}

accepted_in_sandbox() {
  local case="$1" ws="$2" accept
  [[ $case =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  accept="$OUTCOME/$case/accept.sh"
  [ -f "$accept" ] && [ ! -L "$accept" ] && [ -d "$ws" ] && [ ! -L "$ws" ] || return 1
  sandbox_exec "$ws" "$accept"
  verdict_of "$SANDBOX_RC"
  local verdict=$?
  [ "$verdict" -eq 2 ] && [ -z "$SANDBOX_DETAIL" ] && SANDBOX_DETAIL="container exit $SANDBOX_RC"
  return "$verdict"
}

probe_sandbox() {
  [ "${OUTCOME_UNSAFE_HOST_SCORE:-}" = 1 ] && return 0
  local probe good=1 bad=1
  probe="$(mktemp -d)"
  mkdir "$probe/ws"
  echo probe > "$probe/ws/file"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$probe/probe-pass-accept.sh"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$probe/probe-fail-accept.sh"
  chmod +x "$probe"/*.sh
  sandbox_exec "$probe/ws" "$probe/probe-pass-accept.sh"
  [ "$SANDBOX_RC" -eq 0 ] && good=0
  sandbox_exec "$probe/ws" "$probe/probe-fail-accept.sh"
  [ "$SANDBOX_RC" -eq "$ACCEPT_REJECTED" ] && bad=0
  rm -rf "$probe"
  [ "$good" -eq 0 ] && [ "$bad" -eq 0 ] && return 0
  echo "run.sh: the sandbox failed its probe (a known-good workspace must score 0 and a known-bad 10); check that docker is running and the image is intact" >&2
  exit 1
}

accepted() {
  if [ "${OUTCOME_UNSAFE_HOST_SCORE:-}" = 1 ]; then
    accepted_on_host "$@"
  else
    accepted_in_sandbox "$@"
  fi
}

tokens_of() {
  local transcript="$1" usage
  [ -f "$transcript" ] && [ ! -L "$transcript" ] || { echo null; return; }
  usage="$("$CHAIN_RUN" usage "$transcript" 2>/dev/null)" || { echo null; return; }
  jq -e '.input + .cache_read + .cache_write + .output' <<<"$usage" 2>/dev/null || echo null
}

asks_of() {
  local transcript="$1"
  [ -f "$transcript" ] && [ ! -L "$transcript" ] || { echo 0; return; }
  local n
  n="$(jq -Rn '[inputs | fromjson? | .message.content[]? | select(.type? == "tool_use" and .name? == "AskUserQuestion") | .id] | unique | length' \
    "$transcript" "${transcript%.jsonl}"/subagents/*.jsonl 2>/dev/null)" || n=0
  [[ $n =~ ^[0-9]+$ ]] || n=0
  echo "$n"
}

score_run() {
  local case="$1" arm="$2" run="$3" ws="$4" transcript="$5" passed=false errored=false rc=1 refused=""
  [ -n "$ws" ] || ws="$(workspace_of "$transcript")" || refused=1
  if [ -n "$refused" ]; then
    rc=1
  elif [ -n "$ws" ]; then
    accepted "$case" "$ws"
    rc=$?
  else
    rc=2
    SANDBOX_DETAIL="no workspace found for this run in the eval output (sealed/home/cwd missing, or a symlink on the way)"
  fi
  [ "$rc" -eq 0 ] && passed=true
  if [ "$rc" -eq 2 ]; then
    errored=true
    echo "run.sh: sandbox error scoring $case $arm run $run: ${SANDBOX_DETAIL:-unknown}. Either docker failed or the workspace could not be copied or run (unreadable files, escaping symlinks, too large for the sandbox); the acceptance test did not decide this run. Counted as an error." >&2
  fi
  jq -cn --arg case "$case" --arg arm "$arm" --argjson run "$run" --argjson pass "$passed" --argjson error "$errored" \
    --argjson tokens "$(tokens_of "$transcript")" --argjson asks "$(asks_of "$transcript")" \
    '{case: $case, arm: $arm, run: $run, pass: $pass, error: $error, tokens: $tokens, asks: $asks}'
}

render_table() {
  jq -sr --argjson min "$MIN_RUNS" '
    def median: sort | length as $n
      | if $n == 0 then null
        elif $n % 2 == 1 then .[($n - 1) / 2]
        else ((.[$n / 2 - 1] + .[$n / 2]) / 2 | floor) end;
    group_by([.case, .arm])
    | map({case: .[0].case, arm: .[0].arm, runs: length,
           passed: (map(select(.pass)) | length),
           errors: (map(select(.error)) | length),
           tokens: (map(.tokens | select(. != null)) | median),
           asks: (map(.asks) | add)}) as $rows
    | ($rows | map(select(.runs < $min)) | length > 0) as $short
    | ($rows | map(.errors) | add) as $errors
    | (if $short then "**Preliminary**: some case has fewer than \($min) runs, so these numbers are noise-prone.\n\n" else "" end)
      + (if $errors > 0 then "**Sandbox errors**: \($errors) run(s) failed in docker, not in the acceptance test. They are counted as fails and marked in the pass rate; fix docker and re-score before trusting this table.\n\n" else "" end)
      + "| case | arm | runs | pass rate | median tokens | interventions |\n|---|---|---|---|---|---|\n"
      + ($rows | map("| \(.case) | \(.arm) | \(.runs) | \(.passed)/\(.runs)\(if .errors > 0 then " (\(.errors) sandbox errors)" else "" end) | \(.tokens // "n/a") | \(.asks) |") | join("\n"))
      + "\n"'
}

score() {
  local eval_json="$1" out="${2:-}" records body version errors
  [ -f "$eval_json" ] || { echo "run.sh: no eval result at $eval_json" >&2; exit 1; }
  require_sandbox
  records="$(mktemp)"
  while IFS="$FIELD_SEP" read -r case arm run ws transcript; do
    score_run "$case" "$arm" "$run" "$ws" "$transcript"
  done < <(run_entries "$eval_json" | jq -r --arg sep "$FIELD_SEP" \
    '[.case, .arm, .run, (.workspace // ""), (.transcript // "")] | map(tostring) | join($sep)') > "$records"
  version="$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null)"
  body="$(printf '# Outcome results\n\nPlugin sdlc-kit %s. Pass rate counts runs whose hidden acceptance test exits 0. Median tokens sums input, cache read, cache write and output across the main transcript and its subagents. Interventions is the total of AskUserQuestion calls across the runs.\n\n%s' \
    "${version:-unknown}" "$(render_table < "$records")")"
  errors="$(jq -s 'map(select(.error)) | length' "$records")"
  rm -f "$records"
  if [ -n "$out" ]; then printf '%s\n' "$body" > "$out"; else printf '%s\n' "$body"; fi
  [ "$errors" -eq 0 ] || exit 3
}

stop_eval() {
  [ -n "$ACTIVE_EVAL" ] && kill -TERM -- "-$ACTIVE_EVAL" 2>/dev/null
  ACTIVE_EVAL=""
}

run_suite() {
  local stamp out trust=()
  require_sandbox
  probe_sandbox
  [ "${OUTCOME_TRUST_PLUGIN:-}" = 1 ] && trust=(--trust-plugin)
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  out="${OUTCOME_RESULTS_DIR:-$OUTCOME/results}/$stamp"
  mkdir -p "$out"
  trap 'stop_eval; exit 129' HUP
  trap 'stop_eval; exit 130' INT
  trap 'stop_eval; exit 143' TERM
  EVAL_LOG="$out/eval.log" perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' bash -c 'cd "$1" || exit 1; shift; claude plugin eval "$@" 2>&1 | tee "$EVAL_LOG"' _ "$PLUGIN" \
    . --eval-dir evals/outcome --ablation with-without \
    --scaffold --keep-temp --threshold 0 --no-publish \
    --allow-tools Bash Write Edit Read Glob Grep Skill Agent AskUserQuestion \
    --output-dir "$out" --json "$out/result.json" ${trust[@]+"${trust[@]}"} "$@" &
  ACTIVE_EVAL=$!
  wait "$ACTIVE_EVAL"
  ACTIVE_EVAL=""
  unguard_signals
  score "$out/result.json" "${OUTCOME_RESULTS_MD:-$OUTCOME/RESULTS.md}"
}

case "${1:-}" in
  cases) list_cases ;;
  run) shift; run_suite "$@" ;;
  sandbox-build) sandbox_build ;;
  score)
    [ $# -ge 2 ] && [ $# -le 3 ] || usage
    score "$2" "${3:-}"
    ;;
  *) usage ;;
esac
