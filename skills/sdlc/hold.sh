# shellcheck shell=bash disable=SC2034,SC2154
# Holds the runs of the switched-on factory to the user's asks, whatever the guard switches say; sourced by guard.sh.
# A session is held while it has such a run armed: factory-<KEY>.run naming the session, next to <KEY>.switch. A run is
# bound while an open ask limits pushing, publishing or merging anywhere in its repo. A bound run has a few plain ways to
# push its own branch. Any other push is refused with the form to use, never guessed at, and that refusal is not a hard stop.
U=$'\x1f'
WORD="[^$U]*"
FLAGS="(-[^$U]*$U([^-$U]$WORD$U)?)*"
GH="$U($WORD/)?gh$U$FLAGS"
GIT="$U($WORD/)?git$U((-[Cc]|--git-dir|--work-tree|--namespace|--exec-path)$U$WORD$U|-[^$U]*$U)*"
PUSH="${GIT}push$U"
WRITES="$U(-[XfF]$WORD|(--method|--field|--raw-field|--input)(=$WORD)?)$U"
READS="$U(-X|--method)(=|$U)?GET$U"
REPO="$U((https?://[^/$U]+)?/?repos/[^$U]+|\\\$[^$U]+)"
GRAPHQL_MERGES="(merge|enqueue)PullRequest|enablePullRequestAutoMerge|mergeBranch|updateRef|createCommitOnBranch"
MERGES="${GH}pr$U${FLAGS}merge$U|$U$WORD/merge\.sh$U.*$U--head$U|${GH}repo$U${FLAGS}sync$U"
CI="${GH}workflow$U$FLAGS(enable|run)$U|${GH}run$U${FLAGS}rerun$U|$REPO/actions/((runs|jobs)/[^$U]*/rerun|workflows/[^$U]*/(enable|dispatches))"
CHANGED_BY_WRITES="$REPO/(git/refs|contents/|actions/permissions|(merges|pulls/[^/$U]+/merge)([?][^$U]*)?$U)"
ASKS_CHANGE="$U$WORD(asks\.sh|\\\$\{?ASKS\}?)$U(allow|except-factory|satisfy|withdraw)$U"
MOVES_HEAD="${GIT}(checkout|switch|symbolic-ref)$U|${GIT}branch$U(.*$U)?(-m|-M|--move)$U|${GH}pr$U${FLAGS}checkout$U"
ELSEWHERE="$U(--git-dir|--work-tree|GIT_DIR=|GIT_WORK_TREE=)|push\.default|remote\.$WORD\.push"
MOVES_DIR="$U(cd|pushd|popd)$U"

matches() { LC_ALL=C grep -qE -- "$1" <<<"$2"; }
branch_of() { git -C "$1" rev-parse --abbrev-ref "$2" 2>/dev/null; }
repo_of() { origin_repo "$1" | tr '[:upper:]' '[:lower:]'; }
home_of() { head -1 "$G/factory-$1.run"; }

merges_or_starts_ci() {
  local calls
  matches "$MERGES|$CI" "$words" && return
  calls=$(LC_ALL=C grep -E "${GH}api$U" <<<"$words") || return 1
  matches "${GH}api$U(.*$U)?graphql$U" "$calls" && matches "$GRAPHQL_MERGES" "$cmd" && return
  LC_ALL=C grep -E "$CHANGED_BY_WRITES" <<<"$calls" | LC_ALL=C grep -vE "$READS" | LC_ALL=C grep -qE "$WRITES"
}

armed_runs() {
  local marker run
  for marker in "$G"/factory-*.run; do
    run=${marker##*/factory-}; run=${run%.run}
    [ -f "$marker" ] && [ "$(sed -n 2p "$marker")" = "$session" ] && echo "$run"
  done
}

session_runs() {
  local run
  for run in $(armed_runs); do [ ! -f "$G/$run.switch" ] || echo "$run"; done
}

stop_run() {
  mark="$G/${1:-none}"
  decide deny "$2" "$3"
}

worktree_of() {
  git -C "$(home_of "$1")" worktree list --porcelain 2>/dev/null | awk -v ref="branch refs/heads/$1" '/^worktree / { path = substr($0, 10) } $0 == ref { print path }'
}

refuse_form() {
  local run=${1:-} tree=''
  [ -z "$run" ] || tree=$(worktree_of "$run")
  [ -z "$tree" ] || tree=$(printf %q "$tree")
  mark=''
  decide deny "a push that is not in a plain form for the run's own branch" "Not a hard stop: push with only this, in a Bash call of its own: \`git -C ${tree:-<absolute worktree path>} push -u origin HEAD\`. Never push anything else; when the ticket needs another push, hard-stop and name it under 'Needs you' in the report."
}

ask_about() {
  local run=$1 code
  verdict=$(CLAUDE_CODE_SESSION_ID=$session bash "$HOLD_DIR/asks.sh" check "$2" "$(origin_repo "$(home_of "$run")")$3" --factory "$run" 2>/dev/null); code=$?
  [ $code -le 1 ] || stop_run "$run" "the user's asks could not be read" "Hard-stop and name it under 'Needs you' in the report."
  return $code
}

own_branch_allowed() {
  ask_about "$1" push "@$1" || stop_run "$1" "the user's asks do not let this run $2" "$(grep -E '^  (prohibited|unmet)' <<<"$verdict" | head -1 | sed 's/^ *//'). Hard-stop and name the ask under 'Needs you' in the report."
}

bound_runs() {
  local run code
  for run in $runs; do
    bash "$HOLD_DIR/asks.sh" limits "$(origin_repo "$(home_of "$run")")" >/dev/null 2>&1; code=$?
    [ $code = 1 ] || echo "$run"
  done
}

push_args() {
  local list word skip='' args=''
  IFS=$U read -ra list <<<"${1##*"${U}push$U"}"
  for word in ${list[@]+"${list[@]}"}; do
    if [ -n "$skip" ]; then skip=; continue; fi
    case "$word" in
      -u|--set-upstream|-q|--quiet|-v|--verbose|--progress|--porcelain) ;;
      ">"|">>"|"&>"|[0-9]">"|[0-9]">>") skip=1 ;;
      ">"*|"&>"*|[0-9]">"*) ;;
      *) args="$args $word" ;;
    esac
  done
  echo "${args# }"
}

pushes_only_itself() {
  case "$(git -C "$1" config push.default)" in matching|upstream|tracking) return 1 ;; esac
  [ -z "$(git -C "$1" config --get-all remote.origin.push)" ]
}

pushes_to() {
  [ "$1" != "origin $2:$2" ] || return 0
  pushes_only_itself "$3" || case "$1" in "origin HEAD"|"origin HEAD:$2"|"origin HEAD:refs/heads/$2") ;; *) return 1 ;; esac
  case "$1" in "origin $2"|"origin refs/heads/$2") return 0 ;; esac
  [ "$(branch_of "$3" HEAD)" = "$2" ] && ! matches "$MOVES_HEAD" "$words" || return 1
  case "$1" in
    "origin HEAD"|"origin HEAD:$2"|"origin HEAD:refs/heads/$2") return 0 ;;
    origin|"") [ "$(branch_of "$3" '@{push}')" = "origin/$2" ] ;;
    *) return 1 ;;
  esac
}

pushed_from() {
  local to moves
  to=$(LC_ALL=C sed -nE "s/^.*$U-C$U($WORD)$U.*push$U.*/\1/p" <<<"$1")
  if [ -z "$to" ]; then
    moves=$(LC_ALL=C grep -E "$MOVES_DIR" <<<"$words")
    [ -n "$moves" ] || { echo "$cwd"; return; }
    [ "$moves" = "$(head -1 <<<"$words")" ] && [[ $cmd =~ ^[[:space:]]*cd[[:space:]] ]] || return
    to=$(LC_ALL=C sed -nE "s/^${U}cd$U($WORD)$U$/\1/p" <<<"$moves")
  fi
  case "$to" in *[\$\`]*) ;; /*) echo "$to" ;; esac
}

judge_push() {
  local from args repo run here='' checked_out=''
  from=$(pushed_from "$1") args=$(push_args "$1")
  [ -d "$from" ] && ! matches "$ELSEWHERE" "$words" || refuse_form
  repo=$(repo_of "$from")
  for run in $runs; do
    [ "$(repo_of "$(home_of "$run")")" = "$repo" ] || continue
    if pushes_to "$args" "$run" "$from"; then own_branch_allowed "$run" push; return; fi
    ! grep -qx "$run" <<<"$bound" || here=1
    [ "$(branch_of "$from" HEAD)" != "$run" ] || checked_out=$run
  done
  [ -z "$here" ] || refuse_form "$checked_out"
}

hold_pr_create() {
  local run repo
  for run in $bound; do
    repo=$(repo_of "$(home_of "$run")")
    [ "$bound" != "$run" ] && [ "$(repo_of "$cwd")" != "$repo" ] && ! grep -qiF "$repo" <<<"$cmd" || own_branch_allowed "$run" "open a PR"
  done
}

hold_evidence() {
  local run found=''
  for run in $bound; do
    matches "$U$run$U" "$words" || continue
    found=1
    ask_about "$run" push "@proof-assets/$run" \
      || stop_run "$run" "pushing proof images to proof-assets/$run" "The user's asks do not cover that branch: leave the evidence lines out of the PR and go on."
  done
  [ -n "$found" ] || { mark=''; decide deny "pushing proof images for a run that is not named" "Not a hard stop: write the ticket key out in the command."; }
}

hold_to_asks() {
  local runs lone='' merging='' words verdict bound line acts
  runs=$(session_runs)
  [ -n "$runs" ] || return 0
  [ "$(wc -l <<<"$runs")" -gt 1 ] || lone=$runs
  words=$(LC_ALL=C awk -f "$HOLD_DIR/command-words.awk" <<<"$cmd" 2>/dev/null) || words="$U${cmd//[[:space:]]/$U}$U"
  LC_ALL=C grep -E "$ASKS_CHANGE" <<<"$words" | LC_ALL=C grep -qvE "$U--ledger${U}sdlc-" \
    && stop_run "$lone" "changing the user's asks during an unattended run" "Only the user's own session does this. Name the ask under 'Needs you' in the report."
  acts="$PUSH|${GH}pr$U${FLAGS}create$U|$U$WORD/pr-evidence\.sh$U"
  ! merges_or_starts_ci || merging=1
  [ -n "$merging" ] || matches "$acts" "$words" || return 0
  bound=$(bound_runs)
  [ -n "$bound" ] || return 0
  [ -z "$merging" ] || stop_run "$lone" "merging by hand, or switching CI on or running it" "The user's asks leave this to the user. Name it under 'Needs you' in the report."
  ! matches "$U$WORD/pr-evidence\.sh$U" "$words" || hold_evidence
  while IFS= read -r line; do
    ! matches "$PUSH" "$line" || judge_push "$line"
  done <<<"$words"
  ! matches "${GH}pr$U${FLAGS}create$U" "$words" || hold_pr_create
}
