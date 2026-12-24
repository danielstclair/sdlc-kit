# shellcheck shell=bash disable=SC2034,SC2154
# Holds the runs of the switched-on factory to the user's asks, whatever the guard switches say; sourced by guard.sh.
# A session is held while it has such a run armed: factory-<KEY>.run naming the session, next to <KEY>.switch. Commands
# are read as words (command-words.awk), and each push is judged by the checkout it comes from. A run is bound once the
# asks forbid it to push or merge, or an ask has an exception for it: then it may push its own branch and nothing more.
U=$'\x1f'
WORD="[^$U]*"
FLAGS="(-[^$U]*$U([^-$U]$WORD$U)?)*"
GH="$U($WORD/)?gh$U$FLAGS"
GIT="$U($WORD/)?git$U(-[Cc]$U$WORD$U|-[^$U]*$U)*"
PUSH="${GIT}push$U"
WRITES="$U(-X|--method|-f|-F|--field|--raw-field|--input)(=$WORD)?$U"
MERGES="${GH}pr$U${FLAGS}merge$U|$U$WORD/merge\.sh$U.*$U--head$U|${GH}api$U.*(/pulls/[0-9]+/merge|/merges$U|(merge|enqueue)PullRequest|enablePullRequestAutoMerge)|${GH}api$U.*(${WRITES}.*/git/refs|/git/refs.*$WRITES)"
CI="${GH}workflow$U$FLAGS(enable|run)$U|${GH}run$U${FLAGS}rerun$U|${GH}api$U.*/actions/(permissions|(runs|jobs)/[^$U]*/rerun|workflows/[^$U]*/(enable|dispatches))"
ASKS_CHANGE="$U$WORD(asks\.sh|\\\$\{?ASKS\}?)$U(allow|except-factory|satisfy|withdraw)$U"
MOVES_HEAD="${GIT}(checkout|switch|symbolic-ref)$U|${GIT}branch$U(.*$U)?(-m|-M|--move)$U"

matches() { LC_ALL=C grep -qE -- "$1" <<<"$2"; }
branch_of() { git -C "$1" rev-parse --abbrev-ref "$2" 2>/dev/null; }
common_dir() { git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null; }
home_of() { head -1 "$G/factory-$1.run"; }

session_runs() {
  local marker run
  for marker in "$G"/factory-*.run; do
    run=${marker##*/factory-}; run=${run%.run}
    [ -f "$marker" ] && [ -f "$G/$run.switch" ] && [ "$(sed -n 2p "$marker")" = "$session" ] && echo "$run"
  done
}

stop_run() {
  mark="$G/${1:-none}"
  decide deny "$2" "$3"
}

ask_about() {
  local run=$1 code
  verdict=$(CLAUDE_CODE_SESSION_ID=$session bash "$HOLD_DIR/asks.sh" check "$2" "$(origin_repo "$(home_of "$run")")$3" --factory "$run" 2>/dev/null); code=$?
  [ $code -le 1 ] || stop_run "$run" "the user's asks could not be read" "Hard-stop and name it under 'Needs you' in the report."
  return $code
}

is_bound() {
  local verdict
  ask_about "$1" push "@$1" && ! grep -q "(with a factory exception)" <<<"$verdict" && ask_about "$1" merge "#0" && return 1
  return 0
}

path_from() {
  case "$2" in
    *[\$\`]*|-) ;;
    \~|\~/*) echo "$HOME${2#\~}" ;;
    /*) echo "$2" ;;
    *) [ -z "$1" ] || echo "$1/$2" ;;
  esac
}

push_args() {
  local list word skip='' args=''
  IFS=$U read -ra list <<<"${1##*"${U}push$U"}"
  for word in ${list[@]+"${list[@]}"}; do
    if [ -n "$skip" ]; then skip=; continue; fi
    case "$word" in
      -u|--set-upstream|-q|--quiet|-v|--verbose|--progress) ;;
      ">"|">>"|"&>"|[0-9]">"|[0-9]">>") skip=1 ;;
      ">"*|"&>"*|[0-9]">"*) ;;
      *) args="$args $word" ;;
    esac
  done
  echo "${args# }"
}

names_branch() { case "$1" in "origin $2"|"origin $2:$2"|"origin refs/heads/$2") return 0 ;; esac; return 1; }

pushes_head_to() {
  matches "$MOVES_HEAD" "$words" || grep -qE '\([[:space:]]*cd[[:space:]]' <<<"$cmd" && return 1
  case "$1" in
    "origin HEAD"|"origin HEAD:$2"|"origin HEAD:refs/heads/$2") return 0 ;;
    origin|"") [ "$(branch_of "$3" '@{push}')" = "origin/$2" ] ;;
    *) return 1 ;;
  esac
}

destinations() {
  local args=$1 from=$2 ref
  # shellcheck disable=SC2086
  set -- $args
  while [ $# -gt 0 ] && [[ $1 == -* ]]; do shift; done
  [ $# = 0 ] || shift
  [ $# -gt 0 ] || { ref=$(branch_of "$from" '@{push}'); echo "${ref#*/}"; return; }
  for ref in "$@"; do
    ref=${ref#+}; ref=${ref##*:}; ref=${ref#refs/heads/}
    case "$ref" in -*) ;; HEAD) branch_of "$from" HEAD ;; *) echo "$ref" ;; esac
  done
}

judge_push() {
  local from=$1 args run own='' here='' home branch verdict target
  args=$(push_args "$2")
  home=$(common_dir "${from:-/dev/null}")
  if [ -z "$home" ]; then
    for run in $runs; do
      ! is_bound "$run" || stop_run "$lone" "a push whose checkout cannot be told" "Write the path out: git -C <worktree> push -u origin HEAD"
    done
    return
  fi
  branch=$(branch_of "$from" HEAD)
  for run in $runs; do
    [ "$(home_of "$run")" = "$home" ] || continue
    [ -n "$here" ] && [ "$branch" != "$run" ] || here=$run
    ! names_branch "$args" "$run" || own=$run
    [ "$branch" != "$run" ] || ! pushes_head_to "$args" "$run" "$from" || own=$run
  done
  [ -n "$here" ] || return
  if [ -n "$own" ]; then
    ask_about "$own" push "@$own" || stop_run "$own" "the user's asks do not let this run push" "$(grep -E '^  (prohibited|unmet)' <<<"$verdict" | head -1 | sed 's/^ *//'). Hard-stop and name the ask under 'Needs you' in the report."
    return
  fi
  [ "$branch" = "$here" ] || here=$lone
  for run in $runs; do
    [ "$(home_of "$run")" = "$home" ] || continue
    ! is_bound "$run" || stop_run "$here" "pushing anything but the run's own branch" "Push it in a Bash call of its own: git -C <worktree of the ticket> push -u origin HEAD"
    for target in $(destinations "$args" "$from"); do
      ask_about "$run" push "@$target" || stop_run "$here" "the user's asks do not let this run push $target" "Hard-stop and name the ask under 'Needs you' in the report."
    done
  done
}

judge_pushes() {
  local line at=$cwd from to
  while IFS= read -r line; do
    if matches "^${U}cd$U" "$line"; then
      to=$(LC_ALL=C sed -E "s/^${U}cd$U($WORD)$U?.*/\1/" <<<"$line")
      at=$(path_from "$at" "${to:-$HOME}")
    elif matches "$PUSH" "$line"; then
      to=$(LC_ALL=C sed -nE "s/^.*$U-C$U($WORD)$U.*push$U.*/\1/p" <<<"$line")
      from=$at; [ -z "$to" ] || from=$(path_from "$at" "$to")
      judge_push "$from" "$line"
    fi
  done <<<"$words"
}

hold_to_asks() {
  local runs lone='' run words verdict
  runs=$(session_runs)
  [ -n "$runs" ] || return 0
  [ "$(wc -l <<<"$runs")" -gt 1 ] || lone=$runs
  words=$(LC_ALL=C awk -f "$HOLD_DIR/command-words.awk" <<<"$cmd" 2>/dev/null) || words="$U${cmd//[[:space:]]/$U}$U"
  matches "$ASKS_CHANGE" "$words" && ! matches "$U--ledger${U}sdlc-" "$words" \
    && stop_run "$lone" "changing the user's asks during an unattended run" "Only the user's own session does this. Name the ask under 'Needs you' in the report."
  if matches "$MERGES|$CI" "$words"; then
    for run in $runs; do
      ! is_bound "$run" || stop_run "$lone" "merging by hand, or switching CI on or running it" "The user's asks leave this to the user. Name it under 'Needs you' in the report."
    done
  fi
  if matches "$U$WORD/pr-evidence\.sh$U" "$words"; then
    for run in $runs; do
      ! matches "$U$run$U" "$words" || ask_about "$run" push "@proof-assets/$run" \
        || stop_run "$run" "pushing proof images to proof-assets/$run" "The user's asks do not cover that branch: leave the evidence lines out of the PR and go on."
    done
  fi
  ! matches "$PUSH" "$words" || judge_pushes
}
