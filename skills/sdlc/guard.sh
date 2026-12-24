#!/usr/bin/env bash
# PreToolUse hook: blocks risky actions during an sdlc factory run, an stc-mode run (stc-mode-<slug>.run marker holding the
# repo git common dir; see sdlc/chain/run.sh) or an agent-team away run (team-<slug>.away marker, same shape; see agent-team/away.sh;
# team-<slug>.allow-push names the one branch away mode may push, for an authorized QA deploy).
# Active when /tmp/sdlc-guard/<KEY>.unattended exists (written by `run.sh claim`), <KEY> being the ticket
# key in the branch of the dir the call acts on: a tool dir flag or leading `cd` (see lib.sh), the edited file, else cwd
# (in-session workers share the parent's cwd). Also active anywhere in a repo with a factory-<KEY>.run marker (also
# from `claim`), so a cook's `gh … --repo` call from the parent's checkout is still checked. Silent otherwise.
# The repo-wide markers (.run, .away) hold the arming Claude Code session's id on line 2 and cover only that session;
# a gh call naming a run's repo (--repo, a PR URL, repos/…) from the arming session is covered wherever its cwd is;
# with no id on either side (Codex, Antigravity, older markers) they cover every session in the repo.
# Markers live outside .git. Away and stc-mode runs get the full checks below too.
# Each check belongs to a named guard (merge, pr, push, rebase, files, rules) that guards/guards.sh switches on or off;
# a run can't switch its own guards off.
# <KEY>.switch marks a run the switched-on factory queued; hold_to_asks applies to those only, whatever the switches say.
# Every denial is appended to /tmp/sdlc-guard/<KEY>.denied so `run.sh finish` can name it.
# Workers run under the parent session's settings, so the target repo's own .claude/settings.json
# Bash deny/ask rules are enforced here (`git -C x commit` counts as `git commit`); with <KEY>.away (factory away mode)
# an ask rule denies instead, so no run waits on a human.
# ponytail: Bash writes to .env* (redirects, cp) are not caught; only Edit/Write are.

set -uo pipefail
. "$(dirname "$0")/lib.sh"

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
key="$(branch_key "$dir")"
G="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"
session=""
[ "$runtime" = claude ] && session="$(jq -r '.session_id // ""' <<<"$input")"
mark="$G/${key:-none}"
GIT_OPTS='git( +-[^ ;&|]+( +[^- ;&|][^ ;&|]*)?)*'

decide() {
  [ "$1" = deny ] && echo "guard: $2" >> "$mark.denied"
  if [ "$runtime" = agy ]; then
    jq -cn --arg d "$1" --arg r "sdlc guard: $2. $3" '{decision:$d,reason:$r}'
  else
    jq -cn --arg d "$1" --arg r "sdlc guard: $2. $3" \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
  fi
  exit 0
}
deny() {
  guard_on "$1" || return 0
  decide deny "$2" "Unattended runs never do this while the '$1' guard is on: hard-stop and name it under 'Needs you' in the report."
}

relaxed() { [ -f "$mark.unattended" ] && [ -f "$mark.away" ] && [ "$(guard_profile)" = relaxed ] && [ "$(cat "$(guard_switches)/$1" 2>/dev/null)" != on ]; }
U=$'\x1f'
WORD="[^$U]*"
GH="$U($WORD/)?gh$U(-[^$U]*$U([^-$U]$WORD$U)?)*"
PUSH="$U($WORD/)?git$U(-[Cc]$U$WORD$U|-[^$U]*$U)*push$U"
has() { LC_ALL=C grep -qE -- "$1" <<<"$words"; }
branch_of() { git -C "$1" rev-parse --abbrev-ref "$2" 2>/dev/null; }

own_push() {
  local line=$1 at=$2 args
  args=$(LC_ALL=C sed -E "s/^.*${U}push$U//; s/$U(-u|--set-upstream|-q|--quiet|[0-9]?>[^$U]*)(($U)|\$)/$U/g; s/^((-u|--set-upstream|-q|--quiet|[0-9]?>[^$U]*)$U)+//; s/$U+/ /g; s/^ +//; s/ +\$//" <<<"$line")
  case "$args" in
    "origin $key"|"origin $key:$key"|"origin HEAD:$key"|"origin refs/heads/$key") return ;;
    "origin HEAD"|origin|"") ;;
    *) return 1 ;;
  esac
  ! has "$U(checkout|switch|symbolic-ref)$U|$U(-m|-M|--move)$U" && ! grep -qE '\([[:space:]]*cd[[:space:]]' <<<"$cmd" || return 1
  [ "$(branch_of "$at" HEAD)" = "$key" ] || return 1
  [ "$args" = "origin HEAD" ] || [ "$(branch_of "$at" '@{push}')" = "origin/$key" ]
}

only_own_pushes() {
  local line at=${cwd:-.} to from
  while IFS= read -r line; do
    from=$at
    to=$(LC_ALL=C sed -nE "s/^${U}cd$U($WORD)$U.*/\1/p" <<<"$line")
    [ -n "$to" ] || ! LC_ALL=C grep -qE -- "$PUSH" <<<"$line" || to=$(LC_ALL=C sed -nE "s/^.*${U}-C$U($WORD)$U.*${U}?push$U.*/\1/p" <<<"$line")
    case "$to" in "") ;; /*) from=$to ;; *) from=$at/$to ;; esac
    if LC_ALL=C grep -qE -- "$PUSH" <<<"$line"; then own_push "$line" "$from" || return 1; else at=$from; fi
  done <<<"$words"
}

hold_to_asks() {
  local home verdict code words merges ci
  [ -f "$mark.unattended" ] && [ -f "$mark.switch" ] || return 0
  words=$(LC_ALL=C awk -f "$(dirname "$0")/command-words.awk" <<<"$cmd" 2>/dev/null) || words="$U${cmd//[[:space:]]/$U}$U"
  has "$U$WORD(asks\.sh|\\\$\{?ASKS\}?)$U(allow|except-factory|satisfy|withdraw)$U" && ! has "$U--ledger${U}sdlc-" \
    && decide deny "changing the user's asks during an unattended run" "Only the user's own session does this. Name the ask under 'Needs you' in the report."
  merges="${GH}pr$U(-[^$U]*$U([^-$U]$WORD$U)?)*merge$U|$U$WORD/merge\.sh$U.*$U--head$U|${GH}api$U.*(/pulls/[0-9]+/merge|/merges$U|mergePullRequest|enqueuePullRequest)|${GH}api$U.*$U(-X|--method|-f|-F|--field|--raw-field|--input)$U.*/git/refs|${GH}api$U.*/git/refs.*$U(-X|--method|-f|-F|--field|--raw-field|--input)$U"
  ci="${GH}workflow$U(-[^$U]*$U([^-$U]$WORD$U)?)*(enable|run)$U|${GH}run$U(-[^$U]*$U([^-$U]$WORD$U)?)*rerun$U|${GH}api$U.*(/actions/permissions|/actions/(runs|jobs)/[^$U]*/rerun|/actions/workflows/[^$U]*/(enable|dispatches))"
  has "$PUSH|$merges|$ci" || return 0
  home=$(head -1 "$G/factory-$key.run" 2>/dev/null)
  verdict=$(CLAUDE_CODE_SESSION_ID=$session bash "$(dirname "$0")/asks.sh" check push "$(origin_repo "${home:-$dir}")@$key" --factory "$key" 2>/dev/null); code=$?
  [ $code -le 1 ] || decide deny "the user's asks could not be read" "Hard-stop and name it under 'Needs you' in the report."
  has "$PUSH" && [ $code = 1 ] && decide deny "the user's asks do not let this run push" "$(grep -E '^  (prohibited|unmet)' <<<"$verdict" | head -1 | sed 's/^ *//'). Hard-stop and name the ask under 'Needs you' in the report."
  grep -q "(with a factory exception)" <<<"$verdict" || return 0
  has "$merges" && decide deny "merging by hand" "The user's ask lets this run push its own branch; it merges nothing."
  has "$ci" && decide deny "switching CI on or running it" "The user keeps CI off for this repo."
  only_own_pushes || decide deny "pushing anything but the run's own branch" "Push it in a Bash call of its own: git -C <worktree> push -u origin HEAD:$key"
}
on_base_branch() { case "$(git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null)" in main|master|dev) return 0 ;; esac; return 1; }
stages_env_file() {
  grep -oE "$GIT_OPTS +add[[:space:]][^;&|]*" <<<"$cmd" | grep -oE "(^|[[:space:]/\"'])\.env[^[:space:]\"';&|]*" | grep -qvE '\.(example|sample|template|dist)$'
}

if [ ! -f "$mark.unattended" ]; then
  factory="$(repo_marker "$dir" 'factory-*.run' "$session")"
  [ -n "$factory" ] || [ "$tool" != Bash ] || factory="$(named_repo_marker "$cmd" "$session")"
  if [ -n "$factory" ]; then
    key="${factory##*/factory-}"; key="${key%.run}"
    mark="$G/$key"
  else
    away="$(repo_marker "$dir" 'team-*.away' "$session")"
    stc_run="$(repo_marker "$dir" 'stc-mode-*.run' "$session")"
    [ -n "$away$stc_run" ] || allow
    if [ -n "$away" ] && [ "$tool" = Bash ]; then
      mark="${away%.away}"
      slug="${mark##*/team-}"
      away_sh="$(cd "$(dirname "$0")/../agent-team" && pwd)/away.sh"
      away_deny() { guard_on "$1" || return 0; [ -z "$stc_run" ] || echo "guard: $2" >> "${stc_run%.run}.denied"; decide deny "$2" "Away mode never does this while the '$1' guard is on: stop, list it under 'Parked for you', and disarm with: bash $away_sh off $slug"; }
      grep -qE 'gh +pr +merge' <<<"$cmd" && away_deny merge "merging a PR"
      grep -qE 'gh +api\b.*pulls/[0-9]+/merge' <<<"$cmd" && away_deny merge "merging a PR via the API"
      grep -qE 'gh +pr +create' <<<"$cmd" && away_deny pr "opening a PR"
      branch_push_ok() {
        local allowed
        allowed="$(cat "$mark.allow-push" 2>/dev/null)"
        [ -n "$allowed" ] && [ "$(wc -l <<<"$cmd")" -eq 1 ] &&
          grep -qxE "git( +-C +[^ ;&|]+)? +push( +(-u|--set-upstream))? +origin +$allowed *" <<<"$cmd"
      }
      grep -qE "$GIT_OPTS +push([[:space:]]|\$)" <<<"$cmd" && ! branch_push_ok && away_deny push "pushing"
    fi
    if [ -n "$stc_run" ]; then mark="${stc_run%.run}"; else mark="${away%.away}"; fi
  fi
fi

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

case "$tool" in
  Bash)
    grep -qE 'guards\.sh["'\'']? +(off|reset|relaxed)' <<<"$cmd" && decide deny "switching guards off during a run" "Only the user does this, from their own terminal or a session with no run armed."
    grep -qE 'factory/run\.sh["'\'']? +(on|automerge +on)([[:space:]]|$)' <<<"$cmd" && decide deny "switching the factory or its merge setting on during a run" "Only the user does this, from their own terminal or a session with no run armed."
    approves_for_factory "$cmd" && decide deny "approving a ticket for the factory during a run" "Only the user puts factory-ready on a ticket."
    grep -qE '(run\.sh|\$\{?RUN\}?)["'\'']? +send([[:space:]]|$)' <<<"$cmd" && decide deny "messaging the factory as the user during a run" "Only the user sends messages, from a terminal or a session with no run armed. A run answers with run.sh say."
    grep -qE '(run\.sh|\$\{?RUN\}?)["'\'']? +release[[:space:]][^;&|]*--now' <<<"$cmd" && decide deny "releasing without the wait during a run" "Only the user skips the wait, by typing /sdlc release <KEY> in a session with no run armed. A run is released with run.sh release <KEY>."
    hold_to_asks
    stages_env_file && deny files "staging an .env file"
    grep -qE 'gh +pr +merge' <<<"$cmd" && deny merge "merging a PR"
    grep -qE 'gh +api\b.*pulls/[0-9]+/merge' <<<"$cmd" && deny merge "merging a PR via the API"
    grep -qE "$GIT_OPTS +(rebase|pull +(.* )?(--rebase|-r)\b)" <<<"$cmd" && { on_base_branch || ! relaxed rebase; } && deny rebase "rebasing (factory runs sync with git merge origin/<base>)"
    while IFS= read -r push; do
      [ -n "$push" ] || continue
      grep -qE -- '(--force|--mirror|(^|[[:space:]])-f([[:space:]]|$)|[[:space:]]\+[^[:space:]]+)' <<<"$push" && deny push "force or mirror push"
      grep -qE '([[:space:]:]|refs/heads/)(main|master|dev)([[:space:]]|$)' <<<"$push" && deny push "pushing to a base branch"
      on_base_branch && deny push "pushing while on a base branch"
    done < <(grep -oE "$GIT_OPTS +push[^;&|<]*" <<<"$cmd")
    guard_on rules || allow
    repo_settings="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)/.claude/settings.json"
    [ -f "$repo_settings" ] || allow
    while IFS=$'\t' read -r kind rule; do
      body=${rule#Bash(}; body=${body%)}
      while IFS= read -r seg; do
        [ -n "$seg" ] && rule_matches "$body" "$seg" || continue
        [ "$kind" = deny ] && deny rules "repo rule $rule in $repo_settings"
        relaxed rules && continue
        [ -f "$mark.away" ] && decide deny "repo rule $rule in $repo_settings needs a human, and the factory is in away mode" "Hard-stop and name it under 'Needs you' in the report."
        if [ "$runtime" = codex ]; then
          python3 "$(dirname "$0")/confirm.py" "$repo_settings" "$rule" "$dir" "$cmd" && exit 0
          deny rules "approval declined or unavailable for repo rule $rule in $repo_settings"
        fi
        decide ask "repo rule $rule in $repo_settings" "The repo asks a human to approve this."
      done < <(segments "$cmd")
    done < <(jq -r '(.permissions.deny // [] | map("deny\t" + .)) + (.permissions.ask // [] | map("ask\t" + .))
      | .[] | select(test("\tBash\\("))' "$repo_settings" 2>/dev/null)
    ;;
  Edit|Write|MultiEdit|NotebookEdit)
    case "$(basename "$path")" in .env*) deny files "editing $path" ;; esac
    case "$path" in
      */.github/workflows/*) [ -f "$mark.allow-workflows" ] || relaxed files || deny files "editing CI workflow $path (ticket Pointers don't list it)" ;;
    esac
    ;;
esac

allow
