#!/usr/bin/env bash
#   The user's asks as state: what they asked for, forbade or approved, with the conditions they set, kept outside the
#   conversation so a long run or a compaction can't drop them. Ledgers live in $SDLC_KIT_HOME/asks/<ledger>.json.
#   Ledger: --ledger L, else $SDLC_ASKS_LEDGER, else repo-<owner>_<name> from the origin of --dir (default cwd), else default.
#   Targets: owner/repo#N (a PR), owner/repo@branch, owner/repo (covers both), a pattern ending in *, or *.
#
#   asks.sh add [--ledger L] [--dir D] < ask.json      → prints the new id (A<n>). ask.json:
#       {"words":"<the user's words verbatim, or the picked option's label + description>","kind":"goal|constraint|approval|prohibition|preference",
#        "actions":["merge"],"targets":["owner/repo#15"],"conditions":["review fixed","CI green"],"source":"<the question, if any>"}
#       actions: merge|push|release|publish|destroy (* = every action; empty = gates nothing, kept for context)
#       targets: empty = the ask's own repo; * = the ask's own repo, or every repo when recorded outside one
#   asks.sh list [--ledger L] [--dir D] [--all] [--json] → the ledger's open asks, prohibitions and constraints first (--all: every status)
#   asks.sh open [--dir D]                              → open asks of every ledger for this repo (resume, after compaction)
#   asks.sh meet <id> <n|condition text> <target> --evidence E [--sha S] [--ledger L] → one condition met for one target
#   asks.sh unmeet <id> <condition text> <target> [--ledger L] → that condition no longer holds there
#   asks.sh allow <id> <action> <target> --evidence "<the user's words>" [--sha S] [--ledger L] → the user asked for what a
#       prohibition leaves to them ("never merge unless I ask"): that action on that one target, at S when given. Refused
#       for any other prohibition ("never merge", "never without green CI"); those only the user can withdraw
#   asks.sh except-factory <id> [off] --evidence "<the user's words>" [--ledger L] → factory runs may push their own branch
#       and have their PR merged although this prohibition stands. Only `check … --factory KEY` sees it, and it asks the factory whether KEY is such a run
#   asks.sh satisfy|withdraw <id> --evidence E [--ledger L] → close an ask (withdraw: evidence is the user's words)
#   asks.sh settle [--dir D]                            → asks GitHub, and marks `settled` each open approval of this repo, in any ledger, whose
#       actions are all merge or push and whose targets are all PRs that are merged or closed. Lists leave settled asks out; `check` and `limits` still read them, so settling
#       never changes a verdict. A PR that can't be read keeps its ask open; `meet` and `unmeet` open a settled ask again
#   Writers take turns through <ledger>.json.lock. After 3 s the user's ask goes in without it, while settle skips that ledger until next time
#   asks.sh check <action> <target> [--sha S] [--factory KEY] → every open ask, in any ledger, that names the action and covers the target;
#       exit 1 when a prohibition matches that no `allow` covers or a condition is unmet for that target (or was met at another sha than S); none = nothing governs
#   asks.sh limits <owner/repo> → ids of the open asks, in any ledger, that limit pushing, publishing or merging anywhere in it (exit 0), else none (exit 1)
#   asks.sh hook                                        → SessionStart hook (resume, compact): open asks for the session's repo as context
set -uo pipefail
usage() { echo "usage: asks.sh add|list|open|meet|unmeet|allow|except-factory|satisfy|withdraw|settle|check|limits|hook … (see the header of $0)" >&2; exit 2; }
home="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/asks"
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

cmd=${1:-}; [ -n "$cmd" ] || usage; shift
ledger="${SDLC_ASKS_LEDGER:-}" dir=. evidence="" sha="" run="" all="" json="" pos=()
while [ $# -gt 0 ]; do
  case "$1" in
    --ledger) ledger=${2:-}; shift 2 ;;
    --dir) dir=${2:-.}; shift 2 ;;
    --evidence) evidence=${2:-}; shift 2 ;;
    --sha) sha=${2:-}; shift 2 ;;
    --factory) run=${2:-}; shift 2 ;;
    --all) all=1; shift ;;
    --json) json=1; shift ;;
    --*) usage ;;
    *) pos+=("$1"); shift ;;
  esac
done

repo_of() {
  git -C "$1" remote get-url origin 2>/dev/null | sed -nE 's#.*github\.com[:/]+([^/]+/[^/]+)$#\1#p' | sed -E 's#\.git/?$##; s#/$##'
}
repo=$(repo_of "$dir")
[ -n "$ledger" ] || { [ -n "$repo" ] && ledger="repo-${repo//\//_}"; } || true
ledger=$(printf '%s' "${ledger:-default}" | tr -c 'A-Za-z0-9._-' '-')
file="$home/$ledger.json"

save() { local tmp; tmp=$(mktemp "$home/.tmp.XXXXXX") && cat > "$tmp" && mv "$tmp" "$file"; }
locked=''
unlock() { [ -z "$locked" ] || rmdir "$locked" 2>/dev/null; locked=''; }
trap unlock EXIT
lock() {
  local tries=30
  [ -w "$home" ] || return 1
  until mkdir "$file.lock" 2>/dev/null; do
    [ -z "$(find "$file.lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] || { rmdir "$file.lock" 2>/dev/null && continue; }
    [ $((tries -= 1)) -gt 0 ] || return 1
    sleep 0.1
  done
  locked="$file.lock"
}
load() { [ -f "$file" ] && cat "$file" || jq -n --arg l "$ledger" --arg r "$repo" '{ledger:$l, repo:(if $r == "" then null else $r end), asks:[]}'; }
need_open() {
  lock
  jq -e --arg id "$1" '.asks[] | select(.id == $id and (.status | IN("open", "settled")))' "$file" >/dev/null 2>&1 \
    || { echo "asks.sh: no open ask $1 in ledger $ledger" >&2; exit 1; }
}

RULES_FIRST='def rules_first: sort_by(.kind | IN("prohibition", "constraint") | not);'
# shellcheck disable=SC2016
FMT='def fmt: "\(.id) \(.kind) [\(.ledger)]: \(.words | tojson)"
    + (if (.actions | length) > 0 or (.targets | length) > 0 then "\n  scope: \((.actions | join(",")) // "") \(.targets | join(" "))" else "" end)
    + ([.conditions[] | "\n  condition: \(.text)" + ([.met | to_entries[] | " | met for \(.key): \(.value.evidence)"] | join(""))] | join(""))
    + (if .factory then "\n  except factory runs, for their own branch and PR: \(.factory.evidence | tojson)" else "" end)
    + (if .status != "open" then "\n  \(.status): \(.evidence)" else "" end);'

case "$cmd" in
  add)
    [ ${#pos[@]} = 0 ] || usage
    ask=$(jq -ce 'select(type == "object" and (.words | type == "string") and (.words | length) > 0
      and (.kind | IN("goal", "constraint", "approval", "prohibition", "preference")))' 2>/dev/null) \
      || { echo "asks.sh add: stdin must be a JSON object with words and kind (goal|constraint|approval|prohibition|preference)" >&2; exit 2; }
    mkdir -p "$home"
    lock
    out=$(load | jq --argjson a "$ask" --arg at "$(now)" --arg r "$repo" '
      (.asks | map(.id | ltrimstr("A") | tonumber) | max // 0) as $n
      | .asks += [{id: "A\($n + 1)", words: $a.words, kind: $a.kind, source: ($a.source // null),
          actions: ($a.actions // []), targets: ($a.targets // []),
          conditions: [($a.conditions // [])[] | {text: ., met: {}}],
          repo: (if $r == "" then null else $r end), status: "open", evidence: null, created_at: $at, updated_at: $at}]') || exit 1
    save <<<"$out" && jq -r '.asks[-1].id' "$file"
    ;;
  list)
    [ -f "$file" ] || { [ -n "$json" ] && echo '[]' || echo none; exit 0; }
    if [ -n "$json" ]; then
      jq --arg all "$all" "$RULES_FIRST"'[.ledger as $l | .asks[] | select($all != "" or .status == "open") | . + {ledger: $l}] | rules_first' "$file"
    else
      jq -r --arg all "$all" "$RULES_FIRST$FMT"'[.ledger as $l | .asks[] | select($all != "" or .status == "open") | . + {ledger: $l}] | rules_first | map(fmt)
        | if length == 0 then "none" else join("\n") end' "$file"
    fi
    ;;
  open)
    files=$(ls "$home"/*.json 2>/dev/null) || { echo none; exit 0; }
    # shellcheck disable=SC2086
    jq -rs --arg r "$repo" "$RULES_FIRST$FMT"'[.[] | .ledger as $l | .asks[] | select(.status == "open" and ($r == "" or .repo == null or .repo == $r))
      | . + {ledger: $l}] | rules_first | map(fmt) | if length == 0 then "none" else join("\n") end' $files
    ;;
  unmeet)
    [ ${#pos[@]} = 3 ] || usage
    need_open "${pos[0]}"
    out=$(jq --arg id "${pos[0]}" --arg c "${pos[1]}" --arg t "${pos[2]}" --arg at "$(now)" '
      .asks |= map(if .id == $id then .conditions |= map(if .text == $c then del(.met[$t]) else . end) | .status = "open" | .evidence = null | .updated_at = $at else . end)' "$file") || exit 1
    save <<<"$out" && echo "${pos[0]}: not met for ${pos[2]}"
    ;;
  meet)
    [ ${#pos[@]} = 3 ] && [ -n "$evidence" ] || usage
    need_open "${pos[0]}"
    out=$(jq --arg id "${pos[0]}" --arg c "${pos[1]}" --arg t "${pos[2]}" --arg e "$evidence" --arg s "$sha" --arg at "$(now)" '
      .asks |= map(if .id != $id then . else
        (if ($c | test("^[0-9]+$")) then ($c | tonumber) - 1 else ([.conditions[].text] | index($c)) end) as $i
        | if $i == null or $i < 0 or $i >= (.conditions | length) then error("no condition \($c) on \($id)") else . end
        | .conditions[$i].met[$t] = {evidence: $e, sha: (if $s == "" then null else $s end), at: $at} | .status = "open" | .evidence = null | .updated_at = $at end)' "$file") \
      || { echo "asks.sh meet: no condition ${pos[1]} on ${pos[0]}" >&2; exit 1; }
    save <<<"$out" && echo "${pos[0]}: met"
    ;;
  allow)
    [ ${#pos[@]} = 3 ] && [ -n "$evidence" ] || usage
    need_open "${pos[0]}"
    jq -e --arg id "${pos[0]}" '.asks[] | select(.id == $id) | .kind == "prohibition" and (.words | test("\\b(unless|until|without|before)\\b[^.;]{0,40}\\b(ask|say|tell|told|approv|permission|confirm)"; "i"))' "$file" >/dev/null \
      || { echo "asks.sh allow: ${pos[0]} is no prohibition that leaves it to the user to ask; only the user can withdraw it" >&2; exit 1; }
    out=$(jq --arg id "${pos[0]}" --arg a "${pos[1]}" --arg t "${pos[2]}" --arg e "$evidence" --arg s "$sha" --arg at "$(now)" '
      .asks |= map(if .id == $id then .allowed = (.allowed // []) + [{action: $a, target: $t, evidence: $e, sha: (if $s == "" then null else $s end), at: $at}]
        | .updated_at = $at else . end)' "$file") || exit 1
    save <<<"$out" && echo "${pos[0]}: allowed ${pos[1]} ${pos[2]}"
    ;;
  except-factory)
    [ -n "$evidence" ] || usage
    case "${#pos[@]} ${pos[1]:-}" in "1 "|"2 off") ;; *) usage ;; esac
    need_open "${pos[0]}"
    jq -e --arg id "${pos[0]}" '.asks[] | select(.id == $id) | .kind == "prohibition"' "$file" >/dev/null \
      || { echo "asks.sh except-factory: ${pos[0]} is no prohibition" >&2; exit 1; }
    out=$(jq --arg id "${pos[0]}" --arg off "${pos[1]:-}" --arg e "$evidence" --arg at "$(now)" '
      .asks |= map(if .id == $id then .factory = (if $off == "" then {evidence: $e, at: $at} else null end) | .updated_at = $at else . end)' "$file") || exit 1
    save <<<"$out" && echo "${pos[0]}: factory exception ${pos[1]:-on}"
    ;;
  satisfy|withdraw)
    [ ${#pos[@]} = 1 ] && [ -n "$evidence" ] || usage
    need_open "${pos[0]}"
    status=satisfied; [ "$cmd" = withdraw ] && status=withdrawn
    out=$(jq --arg id "${pos[0]}" --arg s "$status" --arg e "$evidence" --arg at "$(now)" '
      .asks |= map(if .id == $id then .status = $s | .evidence = $e | .updated_at = $at else . end)' "$file") || exit 1
    save <<<"$out" && echo "${pos[0]}: $status"
    ;;
  settle)
    [ ${#pos[@]} = 0 ] || usage
    # shellcheck disable=SC2016
    approvals='def on_prs: .status == "open" and .kind == "approval" and ($r == "" or .repo == null or .repo == $r)
      and .actions != [] and all(.actions[]; IN("merge", "push"))
      and .targets != [] and all(.targets[]; test("^[^/#@*\\s]+/[^/#@*\\s]+#[0-9]+$"));'
    ended='{}' at=$(now)
    while IFS= read -r pr; do
      state=$(gh pr view "${pr#*#}" --repo "${pr%#*}" --json state --jq .state 2>/dev/null </dev/null) || continue
      case "$state" in MERGED|CLOSED) ended=$(jq -c --arg pr "$pr" --arg s "$state" '. + {($pr): ($s | ascii_downcase)}' <<<"$ended") ;; esac
    done < <(for file in "$home"/*.json; do [ ! -f "$file" ] || jq -r --arg r "$repo" "$approvals"'.asks[] | select(on_prs) | .targets[]' "$file" 2>/dev/null; done | sort -u)
    for file in "$home"/*.json; do
      [ -f "$file" ] && lock || continue
      seen=$(cat "$file")
      out=$(jq --arg r "$repo" --argjson ended "$ended" --arg at "$at" "$approvals"'
        def over: on_prs and all(.targets[]; $ended[.] != null);
        if any(.asks[]; over) then .asks |= map(if over then .status = "settled" | .updated_at = $at
          | .evidence = (.targets | map("\(.) \($ended[.])") | join(", ")) else . end) else empty end' <<<"$seen" 2>/dev/null)
      [ -z "$out" ] || [ "$(cat "$file")" != "$seen" ] || { save <<<"$out" && jq -r --arg at "$at" '.ledger as $l | .asks[] | select(.status == "settled" and .updated_at == $at) | "\(.id) settled [\($l)]: \(.evidence)"' <<<"$out"; }
      unlock
    done
    ;;
  check)
    [ ${#pos[@]} = 2 ] || usage
    files=$(ls "$home"/*.json 2>/dev/null) || { echo none; exit 0; }
    why=""
    # shellcheck disable=SC2086
    if [ -n "$run" ] && jq -es 'any(.[].asks[]; .status == "open" and .factory != null)' $files >/dev/null; then
      if why=$(bash "$(dirname "$0")/factory/run.sh" covers "$run" "${pos[0]}" "${pos[1]}" "$sha" 2>/dev/null); then why=""; else why=${why:-the factory did not answer}; fi
    fi
    # shellcheck disable=SC2086,SC2016
    out=$(jq -rs --arg a "${pos[0]}" --arg t "${pos[1]}" --arg s "$sha" --arg run "$run" --arg why "$why" '
      def covers($t): ascii_downcase as $p | ($t | ascii_downcase) as $t | $p == "*" or $p == $t or ($p | endswith("*")) and ($t | startswith($p | rtrimstr("*")))
        or ($t | startswith($p + "#")) or ($t | startswith($p + "@"));
      def state: .met[$t] as $m
        | if $m == null then {ok: false, line: "unmet: \(.text)"}
          elif $s != "" and $m.sha != null and $m.sha != $s then {ok: false, line: "unmet: \(.text) (met at \($m.sha[0:7]), head is now \($s[0:7]))"}
          else {ok: true, line: "met:   \(.text) — \($m.evidence)"} end;
      def permitted: ([.allowed[]? | select(.action == $a and .target == $t and ($s == "" or .sha == null or .sha == $s))] | last) as $ok
        | if $ok then {ok: true, line: "allowed: \($ok.evidence | tojson)"}
          elif .factory == null or $run == "" then {ok: false, line: "prohibited"}
          elif $why == "" then {ok: true, line: "allowed for factory run \($run): \(.factory.evidence | tojson)"}
          else {ok: false, line: "prohibited, also for factory run \($run): \($why)"} end;
      ($t | sub("[#@].*$"; "") | ascii_downcase) as $target_repo
      | def own_repo: .repo != null and (.repo | ascii_downcase) == $target_repo;
        def scoped: if (.targets | length) == 0 then own_repo
          else (.repo == null or own_repo) as $star | any(.targets[]; if . == "*" then $star else covers($t) end) end;
      [.[] | .ledger as $l | .asks[] | select(.status | IN("open", "settled"))
        | select((.actions | index("*")) or (.actions | index($a)))
        | select(scoped)
        | . + {ledger: $l}
        | .states = ([.conditions[] | state] + (if .kind == "prohibition" then [permitted] else [] end))]
      | if length == 0 then "none" else
          (map("\(.id) \(.kind) [\(.ledger)]: \(.words | tojson)" + (if .factory then " (with a factory exception)" else "" end) + (if .status == "settled" then " (settled: \(.evidence))" else "" end) + ([.states[] | "\n  \(.line)"] | join(""))) | join("\n"))
          + "\n" + (if any(.[].states[]; .ok | not) then "UNMET" else "OK" end)
        end' $files) || exit 2
    echo "$out"
    [ "$(tail -1 <<<"$out")" != UNMET ]
    ;;
  limits)
    [ ${#pos[@]} = 1 ] || usage
    files=$(ls "$home"/*.json 2>/dev/null) || exit 1
    # shellcheck disable=SC2086,SC2016
    out=$(jq -rs --arg t "${pos[0]}" '
      ($t | ascii_downcase) as $t
      | [.[].asks[] | select((.status | IN("open", "settled")) and (.kind == "prohibition" or (.conditions | length) > 0))
        | select(any(.actions[]; IN("*", "push", "publish", "merge")))
        | (.repo != null and (.repo | ascii_downcase) == $t) as $own
        | select(if (.targets | length) == 0 then $own else any(.targets[]; ascii_downcase | sub("[#@].*$"; "")
            | if . == "*" then $own else . == $t or (endswith("*") and (rtrimstr("*") as $p | $t | startswith($p))) end) end) | .id]
      | if . == [] then "none" else .[] end' $files) || exit 2
    echo "$out"
    [ "$out" != none ]
    ;;
  hook)
    runtime="${pos[0]:-claude}"
    input=$(cat)
    if [ "$runtime" = agy ]; then
      cwd=$(jq -r '.cwd // .workspacePaths[0] // "."' <<<"$input" 2>/dev/null)
    else
      cwd=$(jq -r '.cwd // "."' <<<"$input" 2>/dev/null)
    fi
    open=$(bash "$0" open --dir "${cwd:-.}")
    if [ "$open" = none ]; then
      [ "$runtime" = agy ] && echo '{}'
      exit 0
    fi
    msg="Open asks from the sdlc-kit asks ledger (the user's instructions, constraints and approvals, kept as state). Re-read them now and honor every condition; run \`bash ${0} check <action> <target>\` before a merge, release, publish, delete, or a push to a shared branch the user did not ask for:
$open"
    if [ "$runtime" = agy ]; then
      jq -cn --arg c "$msg" '{injectSteps:[{systemMessage:{systemMessage:$c}}]}'
    else
      jq -cn --arg c "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
    fi
    ;;
  *) usage ;;
esac
