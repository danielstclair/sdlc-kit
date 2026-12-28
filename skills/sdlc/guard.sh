#!/usr/bin/env bash
# PreToolUse hook: blocks risky actions during an sdlc factory run, an stc-mode run (stc-mode-<slug>.run marker holding the
# repo git common dir; see sdlc/chain/run.sh) or an agent-team away run (team-<slug>.away marker, same shape; see agent-team/away.sh;
# team-<slug>.allow-push names the one branch away mode may push, for an authorized QA deploy).
# Active when /tmp/sdlc-guard/<KEY>.unattended exists (written by `run.sh claim`), <KEY> being the ticket
# key in the branch of a dir the call acts on: any tool dir flag or `cd` target on the line that is in a repo with a run (see lib.sh), the edited file, else cwd
# (in-session workers share the parent's cwd). Each command is judged against its own dir flag, else every `cd` target on the line and the cwd
# (the cwd is left out only after a leading plain `cd <repo> &&`); a push denied only for that is sent back with the `git -C <dir> push` form. Also active anywhere in a repo with a factory-<KEY>.run marker (also
# from `claim`), so a cook's `gh … --repo` call from the parent's checkout is still checked. Silent otherwise.
# The repo-wide markers (.run, .away) hold the arming Claude Code session's id on line 2 and cover only that session;
# a gh call naming a run's repo (--repo, a PR URL, repos/…) from the arming session is covered wherever its cwd is;
# with no id on either side (Codex, Antigravity, older markers) they cover every session in the repo.
# Markers live outside .git. Away and stc-mode runs get the full checks below too.
# Each check belongs to a named guard (merge, pr, push, rebase, files, rules) that guards/guards.sh switches on or off;
# a run can't switch its own guards off.
# Runs the switched-on factory queued are also held to the user's asks, whatever the switches say: see hold.sh.
# A line whose guarded commands act on more than one run is sent back to be split, since each run has its own settings and log.
# Every denial but one that asks for another form of the command is appended to /tmp/sdlc-guard/<KEY>.denied so `run.sh finish` can name it.
# Workers run under the parent session's settings, so the target repo's own .claude/settings.json
# Bash deny/ask rules are enforced here (`git -C x commit` counts as `git commit`); with <KEY>.away (factory away mode)
# an ask rule denies instead, so no run waits on a human.
# A run can't write, move or remove the guard switches or its markers from Bash or with an edit tool either; the kit's own scripts still do.
# ponytail: Bash writes to .env* (redirects, cp) are not caught; only Edit/Write are.
# ponytail: commands are matched on their parsed words, so a curl to the API, a script file or interpreter one-liner that calls gh, git or rm inside, a word built from a variable, an alias from git config, and a repo named by --git-dir, --work-tree or GIT_DIR are not caught.

set -uo pipefail
HOLD_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$HOLD_DIR/lib.sh"
. "$HOLD_DIR/hold.sh"

runtime="${1:-claude}"
if [ "$runtime" = codex-probe ]; then
  echo "Codex factory guard did not intercept this command." >&2
  exit 1
fi

input="$(cat)"
allow() {
  [ "$runtime" = agy ] && echo '{}'
  exit 0
}
if [ "$runtime" = codex ] && ! jq -e 'type == "object"' <<<"$input" >/dev/null; then
  echo "Codex factory guard could not read the tool call." >&2
  exit 2
fi
if [ "$runtime" = agy ]; then
  raw_tool="$(jq -r '.toolCall.name // ""' <<<"$input" 2>/dev/null || true)"
  case "$raw_tool" in
    run_command) tool=Bash ;;
    edit_file|write_file|replace_file_content|multi_replace_file_content|write_to_file) tool=Edit ;;
    *) tool="$raw_tool" ;;
  esac
  cwd="$(jq -r '.cwd // .workspacePaths[0] // "."' <<<"$input" 2>/dev/null || echo .)"
  cmd="$(jq -r '.toolCall.args.CommandLine // ""' <<<"$input" 2>/dev/null || true)"
  path="$(jq -r '.toolCall.args.Path // .toolCall.args.TargetFile // ""' <<<"$input" 2>/dev/null || true)"
else
  tool="$(jq -r '.tool_name' <<<"$input")"
  cwd="$(jq -r '.cwd // "."' <<<"$input")"
  cmd="$(jq -r '.tool_input.command // .tool_input.patch // ""' <<<"$input")"
  path="$(jq -r '.tool_input.file_path // .tool_input.notebook_path // ""' <<<"$input")"
fi

if [ "$runtime" = codex ]; then
  if [ "$tool" = Bash ] && [[ "$cmd" =~ ^bash[[:space:]].*/guard\.sh[\"\']?[[:space:]]+codex-probe$ ]]; then
    jq -cn '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:"Codex factory guard is active."}}'
    exit 0
  fi
  if [ "$tool" = apply_patch ]; then
    while IFS= read -r patch_path; do
      verdict="$(jq -cn --arg cwd "$cwd" --arg path "$patch_path" \
        '{tool_name:"Edit",tool_input:{file_path:$path},cwd:$cwd}' | bash "$0" codex)" || {
        echo "Codex factory guard could not check patch path: $patch_path" >&2
        exit 2
      }
      if [ -n "$verdict" ]; then
        printf '%s\n' "$verdict"
        exit 0
      fi
    done < <(sed -nE 's/^\*\*\* (Add File|Delete File|Update File|Move to): (.+)$/\2/p' <<<"$cmd")
    exit 0
  fi
fi
case "$path" in ""|/*) ;; *) path="$cwd/$path" ;; esac
dir="$(target_dir "${cwd:-.}" "$cmd" "$path")"
G="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"
session=""
[ "$runtime" = claude ] && session="$(jq -r '.session_id // ""' <<<"$input")"
has_run() { [ -f "$G/$(branch_key "$1").unattended" ] || [ -n "$(repo_marker "$1" '*.run' "$session")$(repo_marker "$1" 'team-*.away' "$session")" ]; }
argv='' here='' dirs=''
if [ "$tool" = Bash ]; then
  dir=${cwd:-.}
  argv=$(command_words "$cmd")
  here=$(line_dirs "$dir" "$cmd" "$argv")
  dirs=$(while IFS= read -r line; do command_dirs "$line" "$here"; done <<<"$argv" | awk '!seen[$0]++')
fi
MERGE="${GH}pr$U${FLAGS}merge$U"
API_MERGE="${GH}api$U.*pulls/[0-9]+/merge"
REBASE="${GIT}(rebase|pull$U(.*$U)?(--rebase(=$WORD)?|-r))$U"
# kind, git common dir, run and directory of the run a directory belongs to: its own ticket, a factory run the checkout
# only shares, or a run that covers the whole repo.
run_id() {
  local k m='' kind=own
  k=$(branch_key "$1")
  if [ ! -f "$G/$k.unattended" ]; then
    for kind in shared:factory- whole:stc-mode- whole:team-; do
      m=$(repo_marker "$1" "${kind#*:}*.$([ "$kind" = whole:team- ] && echo away || echo run)" "$session")
      [ -z "$m" ] || break
    done
    [ -n "$m" ] || return 0
    k=${m##*/}; k=${k%.*}; k=${k#factory-}; kind=${kind%:*}
  fi
  printf '%s\t%s\t%s\t%s\n' "$kind" "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" "$k" "$1"
}
# The runs that a guarded command on the line acts on. Opening a PR is only guarded in a run that covers the whole repo.
guarded_runs() {
  local check line d
  for check in "merge $MERGE|$API_MERGE" "pr ${GH}pr$U${FLAGS}create$U" "push $PUSH" "rebase $REBASE" "files ${GIT}add$U(.*[$U/])?\.env"; do
    guard_on "${check%% *}" || continue
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      while IFS= read -r d; do printf '%s\t%s\n' "${check%% *}" "$d"; done <<<"$(command_dirs "$line" "$here")"
    done <<<"$(LC_ALL=C grep -E -- "${check#* }" <<<"$argv")"
  done | awk -F'\t' 'NR == FNR { kind[$4] = $1; row[$4] = $0; next } ($2 in row) && ($1 != "pr" || kind[$2] == "whole") && !seen[$2]++ { print row[$2] }' <(echo "$runs") -
}
all_runs=$(while IFS= read -r d; do [ -z "$d" ] || run_id "$d"; done <<<"$dirs")
# A checkout that only shares a factory run gives way to a ticket worktree of the same repo on the line.
runs=$(awk -F'\t' '
  { line[NR] = $0; if ($1 == "own") owned[$2] = 1 }
  END { for (i = 1; i <= NR; i++) { split(line[i], f, "\t"); if (f[1] != "shared" || !(f[2] in owned)) print line[i] } }' <<<"$all_runs")
run_dir=$dir several_runs=''
if [ "$(cut -f3 <<<"$runs" | sort -u | wc -l)" -gt 1 ]; then
  acting=$(guarded_runs)
  [ "$(cut -f3 <<<"$acting" | sort -u | wc -l)" -le 1 ] || several_runs=1
  [ -z "$acting" ] || runs=$acting$'\n'$runs
fi
[ -z "$runs" ] || run_dir=$(head -1 <<<"$runs" | cut -f4-)
key="$(branch_key "$run_dir")"
mark="$G/${key:-none}"

decide() {
  [ "$1" = deny ] && [ -n "$mark" ] && echo "guard: $2" >> "$mark.denied"
  if [ "$runtime" = agy ]; then
    jq -cn --arg d "$1" --arg r "sdlc guard: $2. $3" '{decision:$d,reason:$r}'
  else
    jq -cn --arg d "$1" --arg r "sdlc guard: $2. $3" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
  fi
  exit 0
}
split_runs() {
  mark=''
  decide deny "guarded commands on a line that act on more than one run" "Not a hard stop: send each run's commands as a Bash call of its own, with \`git -C <dir>\` or a leading \`cd <dir> &&\`. A command that names no directory counts for the session's own."
}
deny() {
  guard_on "$1" || return 0
  decide deny "$2" "Unattended runs never do this while the '$1' guard is on: hard-stop and name it under 'Needs you' in the report."
}

relaxed() { [ -f "$mark.unattended" ] && [ -f "$mark.away" ] && [ "$(guard_profile)" = relaxed ] && [ "$(cat "$(guard_switches)/$1" 2>/dev/null)" != on ]; }
on_base_branch() {
  local d found=1
  off_base=''
  while IFS= read -r d; do
    case "$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null)" in main|master|dev) found=0 ;; ?*) off_base=$d ;; esac
  done <<<"$(command_dirs "$1" "$here")"
  return "$found"
}
push_on_base() {
  on_base_branch "$1" || return 0
  [ -z "$off_base" ] || ! guard_on push || { mark=''; decide deny "a push on a line that moves between directories, one of them on a base branch" "Not a hard stop: if the push is for $off_base, run it as a Bash call of its own: \`git -C $off_base push …\`."; }
  deny push "pushing while on a base branch"
}
stages_env_file() {
  LC_ALL=C grep -E "${GIT}add$U" <<<"$argv" | tr "$U" '\n' | grep -E '(^|/)\.env' | grep -qvE '\.(example|sample|template|dist)$'
}
tidy() {
  local name="([^/$U.][^/$U]*|\.[^/$U.][^/$U]*|\.\.[^/$U]+)"
  LC_ALL=C sed -E ":a
s#//+#/#g; s#/\./#/#g; s#/\.($U|\$)#\1#g; s#(^|[/$U])$name/\.\.(/|$U|\$)#\1\3#
ta" <<<"$1"
}
tampers() {
  local w kit="${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}" dir place verb
  w=$(tidy "$argv"); kit=$(tidy "$kit"); dir=$(tidy "$G")
  w=${w//"$kit"/\$SDLC_KIT_HOME}; w=${w//"$dir"/\$SDLC_GUARD_DIR}
  local guard="(${WORD}SDLC_GUARD_DIR\}?|($WORD/)?sdlc-guard)"
  local kit_dir="$WORD(\.claude/sdlc-kit|SDLC_KIT_HOME\}?)(/guards)?"
  dir="$kit_dir|$guard"
  place="((($kit_dir)(/[^$U/]*[*?[]$WORD)?|$guard(/${WORD}[*?[]$WORD)?)/?|($WORD/)?(sdlc-kit|${WORD}SDLC_KIT_HOME\}?)/(\.?/)*guards/$WORD|$guard/${WORD}[.{,](unattended|run|away|switch|allow-push)([,}]$WORD)?)"
  verb="rm|rmdir|unlink|shred|mv|cp|ln|install|rsync|tee|truncate|chmod|chown|dd"
  matches "${U}[^${U}[:space:]]*>>?$U?$place$U|$U($WORD/)?($verb|touch)$U(.*$U)?(of=)?$place$U|$U($WORD/)?(sed|perl)$U(.*$U)?(-[a-zA-Z]*i$WORD|--in-place$WORD)$U(.*$U)?$place$U|$U($WORD/)?find$U(.*$U)?$place$U.*$U-(delete|exec|execdir|ok)$U" "$w" && return
  matches "$U(cd|pushd)$U($dir)/?$U" "$w" || return
matches "$U($WORD/)?($verb|sed|perl|find)$U" "$w" && return
LC_ALL=C grep -oE "${U}[0-9&<]*>[>&|]?$U?$WORD" <<<"$w" | LC_ALL=C grep -qvE ">[>&|]?$U?/|>&[0-9-]+\$"
}
edits_guard_file() {
  local p
  p=$(tidy "$path")
  [[ $p == "$(tidy "$(guard_switches)")"/* || $p == */.claude/sdlc-kit/guards/* ]] && return
  [[ $p == "$(tidy "$G")"/* || $p == */sdlc-guard/* ]] && [[ $p =~ \.(unattended|run|away|switch|allow-push)$ ]]
}
keep_markers() {
  case "$tool" in Bash) tampers ;; Edit|Write|MultiEdit|NotebookEdit) edits_guard_file ;; *) false ;; esac || return 0
  decide deny "writing, moving or removing the guard switches or a run marker during a run" "Only the user does this, from their own terminal or a session with no run armed. A run ends with its own script (run.sh finish, away.sh off)."
}

[ "$tool" != Bash ] || hold_to_asks

FACTORY_HOME="${SDLC_FACTORY_HOME:-$HOME/.claude/sdlc-factory}"
SWITCH_FILES='(mode|automerge|decide|triage|watch)'

switches_factory_on() {
  local u=$'\x1f' ref='$SDLC_FACTORY_HOME' words='' place file lead var
  words=$(LC_ALL=C awk -f "$HOLD_DIR/command-words.awk" <<<"$1" 2>/dev/null)
  matches "${GIT}commit$U|${GH}pr$U" "$words" || ! grep -qE '(factory/run\.sh|\$\{?RUN\}?)["'\'']? +(on|automerge +on|triage +on|decide +on)([[:space:]]|$)' <<<"$1" || return 0
  [ -n "$words" ] || return 1
  words=${words//"$FACTORY_HOME"/$ref}
  matches "$u([^$u]*run\.sh|\\\$[^$u]*)$u(automerge|triage|decide)${u}on$u|$u([^$u]*factory/run\.sh|\\\$\{?RUN\}?)${u}on$u" "$words" && return
  [[ ${cwd%/} == */sdlc/factory ]] || matches "$u(cd|pushd)$u([^$u]*/)?sdlc/factory/?$u" "$words" && matches "$u(\./)?run\.sh${u}on$u" "$words" && return
  place="([^$u]*/)?\.claude/sdlc-factory\}?|\\\$\{?SDLC_FACTORY_HOME\}?"
  file="($place)/"
  for var in $(LC_ALL=C grep -oE "${u}[A-Za-z_][A-Za-z0-9_]*=($place)/?$u" <<<"$words" | sed -E "s/^$u([A-Za-z0-9_]+)=.*/\1/"); do file="$file|\\\$\{?$var\}?/"; done
  if [ "${cwd%/}" = "$FACTORY_HOME" ] || matches "$u(cd|pushd)$u($place)/?$u" "$words"; then file="$file|(\./)?"; fi
  file="($file)$SWITCH_FILES"
  lead="^$u((if|then|do|else|while|!|\{|time|sudo|command|env|[A-Za-z_]+=[^$u]*)$u)*([^$u]*/)?"
  matches "${u}[^${u}[:space:]]*>>?$u?$file$u|$lead(touch|tee|truncate)$u(.*$u)?$file$u|$lead(cp|mv|ln|install|rsync)$u(.*$u)?$file$u([0-9&]*>.*)?\$|$lead(sed|perl)$u(.*$u)?(-[a-zA-Z]*i|--in-place)(.*$u)$file$u|$lead(dd)$u(.*$u)?of=$file$u" "$words"
}
keep_switches_off() {
  case "$tool" in
    Bash) switches_factory_on "$cmd" || return 0 ;;
    Edit|Write|MultiEdit|NotebookEdit) [[ $path == "$FACTORY_HOME"/* ]] && grep -qxE "$SWITCH_FILES" <<<"${path#"$FACTORY_HOME"/}" || return 0 ;;
    *) return 0 ;;
  esac
  decide deny "switching the factory, its merge or decide setting, or auto-triage on during a run" "Only the user does this, from their own terminal or a session with no run armed."
}
armed=''
[ -z "$session" ] || armed=$(armed_runs)
if [ -n "$armed" ]; then
  own=$mark
  [ -f "$mark.unattended" ] || { [ "$(wc -l <<<"$armed")" -gt 1 ] && mark="$G/none" || mark="$G/$armed"; }
  keep_switches_off
  keep_markers
  mark=$own
fi
[ "$tool" = Bash ] || ! has_run "${cwd:-.}" || keep_markers

[ -z "$several_runs" ] || split_runs
if [ ! -f "$mark.unattended" ]; then
  factory="$(repo_marker "$run_dir" 'factory-*.run' "$session")"
  [ -n "$factory" ] || [ "$tool" != Bash ] || factory="$(named_repo_marker "$cmd" "$session")"
  if [ -n "$factory" ]; then
    key="${factory##*/factory-}"; key="${key%.run}"
    mark="$G/$key"
  else
    away="$(repo_marker "$run_dir" 'team-*.away' "$session")"
    stc_run="$(repo_marker "$run_dir" 'stc-mode-*.run' "$session")"
    [ -n "$away$stc_run" ] || allow
    if [ -n "$away" ] && [ "$tool" = Bash ]; then
      mark="${away%.away}"
      slug="${mark##*/team-}"
      away_sh="$(cd "$(dirname "$0")/../agent-team" && pwd)/away.sh"
      away_deny() { guard_on "$1" || return 0; [ -z "$stc_run" ] || echo "guard: $2" >> "${stc_run%.run}.denied"; decide deny "$2" "${3:-}Away mode never does this while the '$1' guard is on: stop, list it under 'Parked for you', and disarm with: bash $away_sh off $slug"; }
      matches "$MERGE" "$argv" && away_deny merge "merging a PR"
      matches "$API_MERGE" "$argv" && away_deny merge "merging a PR via the API"
      matches "${GH}pr$U${FLAGS}create$U" "$argv" && away_deny pr "opening a PR"
      branch_push_ok() {
        local allowed
        allowed="$(cat "$mark.allow-push" 2>/dev/null)"
        [ -n "$allowed" ] && [ "$(wc -l <<<"$cmd")" -eq 1 ] &&
          grep -qxE "git( +-C +[^ ;&|]+)? +push( +(-u|--set-upstream))? +origin +$allowed *" <<<"$cmd"
      }
      lone_push() {
        local allowed top
        allowed="$(cat "$mark.allow-push" 2>/dev/null)" top="$(git -C "$run_dir" rev-parse --show-toplevel 2>/dev/null)"
        [ -n "$allowed" ] && [[ $top != *[[:space:]]* ]] && grep -qE "push( +(-u|--set-upstream))? +origin +$allowed([[:space:];&|)]|\$)" <<<"$cmd" || return 0
        echo "One push is allowed, with only this in a Bash call of its own: \`git -C $top push -u origin $allowed\`. Anything else: "
      }
      matches "$PUSH" "$argv" && ! branch_push_ok && away_deny push "pushing" "$(lone_push)"
    fi
    if [ -n "$stc_run" ]; then mark="${stc_run%.run}"; else mark="${away%.away}"; fi
  fi
fi

# The mark of the run a directory belongs to, else the line's.
rule_mark() {
  local k
  k=$(awk -F'\t' -v dir="$1" '
    NR == FNR { if ($1 == "own" && !($2 in owned)) owned[$2] = $3; next }
    $4 == dir { print ($1 == "shared" && ($2 in owned)) ? owned[$2] : $3; exit }' <(echo "$all_runs") <(echo "$all_runs"))
  if [ -n "$k" ]; then echo "$G/$k"; else echo "$line_mark"; fi
}

approves_for_factory() {
  local u=$'\x1f' words word="[^"$'\x1f'"]*" flags write api
  grep -qE 'factory-ready|label' <<<"$1" || return 1
  words=$(LC_ALL=C awk -f "$(dirname "$0")/command-words.awk" <<<"$1" 2>/dev/null) || { grep -qE 'factory-ready|[[:space:]]label[[:space:]]' <<<"$1"; return; }
  LC_ALL=C grep -qE "$u($word/run\.sh|run\.sh|\\\$\{?RUN\}?)${u}label$u|${u}label$u$word@[/\$~.]" <<<"$words" && return
  grep -q 'factory-ready' <<<"$1" || return 1
  grep -qE 'ticket-file\.sh["'\'']? .*[[:space:]]new[[:space:]]' <<<"$1" && grep -qE '^labels:.*factory-ready' <<<"$1" && return
  LC_ALL=C grep -qE "ticket-file\.sh$u$word${u}label$u$word$u${word}factory-ready" <<<"$words" && return
  flags="(-$word$u([^-$u]$word$u)?)*"
  write="$u($word/)?gh$u$flags(issue|pr)$u$flags(create|edit)$u|$u${word}sous\)?$u(add|edit)$u|$u($word/)?acli${u}jira${u}workitem$u(create|edit)$u"
  LC_ALL=C grep -E "$write" <<<"$words" | LC_ALL=C grep -qE "$u(--(add-)?labels?(=|$u)|-l=?$u?)${word}factory-ready" && return
  api=$(LC_ALL=C grep -E "$u($word/)?gh$u${flags}api$u" <<<"$words" | LC_ALL=C grep -vE "$u(-X|--method)(=|$u)?(GET|DELETE)$u")
  LC_ALL=C grep -qE "$u(-f|-F|--(raw-)?field)(=|$u)?labels(\[\])?=${word}factory-ready" <<<"$api" && return
  LC_ALL=C grep -E "issues/[^/$u]+/labels" <<<"$api" | LC_ALL=C grep -qE "$u(-f|-F|--(raw-)?field|--input|-X|--method)" && return
  LC_ALL=C grep -q -- "$u--input" <<<"$api" && grep -qE '"labels"[[:space:]]*:' <<<"$1"
}

feeds_auto_triage() {
  local u=$'\x1f' triage="${SDLC_FACTORY_HOME:-$HOME/.claude/sdlc-factory}/triage" words gh calls api call repo named triaged d
  [ -f "$mark.unattended" ] && [ -s "$triage" ] || return 1
  words=$(LC_ALL=C awk -f "$HOLD_DIR/command-words.awk" <<<"$1" 2>/dev/null) || return 1
  gh="$u([^$u]*/)?gh$u(-[^$u]*$u([^-$u][^$u]*$u)?)*"
  calls=$(LC_ALL=C grep -E "${gh}issue$u(.*$u)?(create|new|transfer)$u|${gh}issue$u(.*$u)?edit$u.*$u--remove-label(=|$u)[^$u]*follow-up" <<<"$words")
  api=$(LC_ALL=C grep -E "${gh}api$u.*(repos/[^$u]+/issues([?][^$u]*)?$u|repos/[^$u]+/issues/[^/$u]+/labels)|createIssue|removeLabels" <<<"$words" \
    | LC_ALL=C grep -vE "$u(-X|--method)(=|$u)?GET$u" | LC_ALL=C grep -E "$u(-[XfF]|--method|--(raw-)?field|--input)|createIssue|removeLabels")
  triaged=$(while read -r d; do origin_repo "$d" || true; done < "$triage" | grep .) || return 1
  while IFS= read -r call; do
    [ -n "$call" ] || continue
    repo=$(LC_ALL=C sed -nE "s#.*$u(--repo|-R)(=|$u)?([^$u]+).*#\3#p" <<<"$call")
    [ -n "$repo" ] || ! LC_ALL=C grep -qE "${gh}api$u" <<<"$call" || repo=$(LC_ALL=C sed -nE "s#.*$u(https://api\.github\.com)?/?repos/([^/$u]+/[^/$u?]+).*#\2#p" <<<"$call")
    case "$repo" in *'$'*) return 0 ;; ''|*'{'*|:*|*/:*) repo=$(while IFS= read -r d; do origin_repo "$d"; done <<<"$(command_dirs "$call" "$here")") ;; esac
    repo=${repo#*github.com/}
    named=$(tr "$u" '\n' <<<"$call" | LC_ALL=C sed -nE 's#^(https://github\.com/)?([^/[:space:]]+/[^/[:space:]]+)(/issues/[0-9]+)?$#\2#p')
    ! grep -qixF -- "$triaged" <<<"${repo%.git}"$'\n'"$named" || return 0
  done <<<"$calls"$'\n'"$api"
  return 1
}

case "$tool" in
  Bash)
    keep_markers
    matches "$U${WORD}guards\.sh$U(off|reset|relaxed)$U" "$argv" && decide deny "switching guards off during a run" "Only the user does this, from their own terminal or a session with no run armed."
    keep_switches_off
    approves_for_factory "$cmd" && decide deny "approving a ticket for the factory during a run" "Only the user puts factory-ready on a ticket."
    feeds_auto_triage "$cmd" && decide deny "opening an issue, or taking a follow-up label off one, where the factory picks issues by itself" "It would be giving itself work. Leave it as a note on the PR."
    grep -qE '(run\.sh|\$\{?RUN\}?)["'\'']? +send([[:space:]]|$)' <<<"$cmd" && decide deny "messaging the factory as the user during a run" "Only the user sends messages, from a terminal or a session with no run armed. A run answers with run.sh say."
    grep -qE '(run\.sh|\$\{?RUN\}?)["'\'']? +release[[:space:]][^;&|]*--now' <<<"$cmd" && decide deny "releasing without the wait during a run" "Only the user skips the wait, by typing /sdlc release <KEY> in a session with no run armed. A run is released with run.sh release <KEY>."
    stages_env_file && deny files "staging an .env file"
    matches "$MERGE" "$argv" && deny merge "merging a PR"
    matches "$API_MERGE" "$argv" && deny merge "merging a PR via the API"
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      { on_base_branch "$line" || ! relaxed rebase; } && deny rebase "rebasing (factory runs sync with git merge origin/<base>)"
    done < <(LC_ALL=C grep -E "$REBASE" <<<"$argv")
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      push="$U${line#*"${U}push$U"}"
      matches "$U(--force$WORD|--mirror|-[a-zA-Z]*f[a-zA-Z]*|\+$WORD)$U" "$push" && deny push "force or mirror push"
      matches "($U|:|refs/heads/)(main|master|dev)$U" "$push" && deny push "pushing to a base branch"
      push_on_base "$line"
    done < <(LC_ALL=C grep -E "$PUSH" <<<"$argv")
    guard_on rules || allow
    ask_rule='' line_mark=$mark
    while IFS= read -r part <&4; do
      seg=$(segments "$part")
      [ -n "$seg" ] || continue
      checked=''
      while IFS= read -r dir <&3; do
        repo_settings="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)/.claude/settings.json"
        [ -f "$repo_settings" ] || continue
        case "$checked" in *"|$repo_settings|"*) continue ;; esac
        checked="$checked|$repo_settings|"
        while IFS=$'\t' read -r kind rule; do
          body=${rule#Bash(}; body=${body%)}
          rule_matches "$body" "$seg" || continue
          mark=$(rule_mark "$dir")
          [ "$kind" = deny ] && deny rules "repo rule $rule in $repo_settings"
          relaxed rules && continue
          [ -f "$mark.away" ] && decide deny "repo rule $rule in $repo_settings needs a human, and the factory is in away mode" "Hard-stop and name it under 'Needs you' in the report."
          [ -n "$ask_rule" ] || { ask_rule=$rule; ask_settings=$repo_settings; ask_dir=$dir; ask_mark=$mark; }
        done < <(jq -r '(.permissions.deny // [] | map("deny\t" + .)) + (.permissions.ask // [] | map("ask\t" + .))
          | .[] | select(test("\tBash\\("))' "$repo_settings" 2>/dev/null)
      done 3< <(while IFS= read -r line; do command_dirs "$line" "$here"; done <<<"$(command_words "$part")" | awk '!seen[$0]++')
    done 4< <(split_segments "$cmd")
    [ -n "$ask_rule" ] || allow
    mark=$ask_mark
    if [ "$runtime" = codex ]; then
      python3 "$(dirname "$0")/confirm.py" "$ask_settings" "$ask_rule" "$ask_dir" "$cmd" && exit 0
      deny rules "approval declined or unavailable for repo rule $ask_rule in $ask_settings"
    fi
    decide ask "repo rule $ask_rule in $ask_settings" "The repo asks a human to approve this."
    ;;
  Edit|Write|MultiEdit|NotebookEdit)
    case "$(basename "$path")" in .env*) deny files "editing $path" ;; esac
    case "$path" in
      */.github/workflows/*) [ -f "$mark.allow-workflows" ] || relaxed files || deny files "editing CI workflow $path (ticket Pointers don't list it)" ;;
    esac
    ;;
esac

allow
