#!/usr/bin/env bash
# PreToolUse hook: before a PR merge (`gh pr merge`, `gh api …/pulls/N/merge`, release/merge.sh --head, a GraphQL merge
# or enqueue mutation) it denies when
#   1. the `asks` guard is on and `asks.sh check merge <owner/repo#N> --sha <head>` reports an unmet condition or a prohibition, or
#   2. the `review` guard is on, the PR merges into the repo's default branch or a protected branch, and no review marker
#      (review/reviewed.sh) covers the PR's current head over the whole range since the merge base, or the same
#      change (patch-id) at an earlier head, as after a rebase.
# Both are on until the user switches them off (guards/guards.sh). With either on it fails closed: a merge whose PR can't
# be resolved is denied. Silent for every other command. SDLC_MERGE_GATE=off in the client's environment turns both off
# for that session.

set -uo pipefail
. "$(dirname "$0")/lib.sh"
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/hold.sh"

runtime="${1:-claude}"
allow() {
  [ "$runtime" = agy ] && echo '{}'
  exit 0
}
input="$(cat)"
[ "${SDLC_MERGE_GATE:-}" = off ] && allow
guard_on asks || guard_on review || allow
if [ "$runtime" = agy ]; then
  [ "$(jq -r '.toolCall.name // ""' <<<"$input" 2>/dev/null || true)" = run_command ] || allow
  cmd="$(jq -r '.toolCall.args.CommandLine // ""' <<<"$input" 2>/dev/null || true)"
  cwd="$(jq -r '.cwd // .workspacePaths[0] // "."' <<<"$input" 2>/dev/null || echo .)"
else
  [ "$(jq -r '.tool_name' <<<"$input")" = Bash ] || allow
  cmd="$(jq -r '.tool_input.command // ""' <<<"$input")"
  cwd="$(jq -r '.cwd // "."' <<<"$input")"
fi

deny() {
  if [ "$runtime" = agy ]; then
    jq -cn --arg r "sdlc-kit merge gate: $1
Stop and tell the user what is unmet. Only the user can override: they switch the guard off (/sdlc-kit:guards; never do that unasked), merge it themselves, or restart Antigravity with SDLC_MERGE_GATE=off." \
      '{decision:"deny",reason:$r}'
  else
    jq -cn --arg r "sdlc-kit merge gate: $1
Stop and tell the user what is unmet. Only the user can override: they switch the guard off (/sdlc-kit:guards; never do that unasked), merge it themselves, or restart Claude Code with SDLC_MERGE_GATE=off." \
      '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  fi
  exit 0
}

words="$(command_words "$cmd")"
stripped="$(sed -E "s/\"[^\"]*\"/Q/g; s/'[^']*'/Q/g" <<<"$cmd")"
repo="" sel=""
api_merge="$U(https?://[^/$U]+)?/?repos/([^/$U]+/[^/$U]+)/pulls/([0-9]+)/merge([?]$WORD)?$U"
if [[ $stripped =~ repos/([^/[:space:]]+/[^/[:space:]]+)/pulls/([0-9]+)/merge ]]; then
  repo=${BASH_REMATCH[1]} sel=${BASH_REMATCH[2]}
elif seg="$(LC_ALL=C grep -m1 -E "${GH}api$U(.*$U)?${api_merge#"$U"}" <<<"$words")" && [[ $seg =~ $api_merge ]]; then
  repo=${BASH_REMATCH[2]} sel=${BASH_REMATCH[3]}
elif [[ $stripped =~ merge\.sh[\"\']?[[:space:]]+([^[:space:]]+/[^[:space:]]+)[[:space:]]+([0-9]+)[[:space:]]+--head ]]; then
  repo=${BASH_REMATCH[1]} sel=${BASH_REMATCH[2]}
elif seg="$(LC_ALL=C grep -m1 -E "${GH}pr$U${FLAGS}merge$U" <<<"$words")"; then
  prev="" past=""
  IFS=$U read -ra toks <<<"${seg#*"gh$U"}"
  for tok in "${toks[@]}"; do
    case "$prev" in --repo|-R) repo=$tok ;; esac
    case "$tok" in
      --repo=*) repo=${tok#--repo=} ;;
      -R?*) repo=${tok#-R} ;;
      -*) ;;
      *) case "$prev" in --repo|-R|-t|--subject|-b|--body|-F|--body-file|--match-head-commit|-A|--author-email) ;; *)
        if [ -z "$past" ]; then [ "$tok" != merge ] || past=1; elif [ -z "$sel" ]; then sel=$tok; fi ;;
      esac ;;
    esac
    prev=$tok
  done
elif matches "${GH}api$U(.*$U)?graphql$U" "$words" && grep -qE 'mergePullRequest|enqueuePullRequest' <<<"$cmd"; then
  deny "a GraphQL merge can't be checked against the asks ledger or a review. Merge with gh pr merge <N> --repo <owner/repo> instead."
else
  allow
fi

[ -n "$sel" ] || repo=""
pr=""
if [ -n "$repo" ] && [[ $sel =~ ^[0-9]+$ ]]; then
  pr="$(gh api "repos/$repo/pulls/$sel" --jq '{number,url:.html_url,headRefOid:.head.sha,baseRefName:.base.ref}' 2>/dev/null || true)"
fi
if [ -z "$pr" ]; then
  dirs="$(command_dirs "${seg:-}" "$(line_dirs "$cwd" "$cmd" "$words")" | while IFS= read -r d; do git -C "$d" rev-parse --show-toplevel 2>/dev/null || echo "$d"; done | sort -u)"
  [ "$(wc -l <<<"$dirs")" -le 1 ] || [ -n "$repo" ] || [[ $sel == http* ]] ||
    deny "this line moves between directories, so the gate can't tell which repo's PR${sel:+ $sel} it merges. Merge in a Bash call of its own and name the repo: gh pr merge <N> --repo <owner/repo>."
  pr="$(cd "$(head -1 <<<"$dirs")" 2>/dev/null && gh pr view ${sel:+"$sel"} ${repo:+--repo "$repo"} --json number,url,headRefOid,baseRefName 2>/dev/null || true)"
fi
[ -n "$pr" ] || deny "could not resolve the PR this merges (${repo:-no repo}${sel:+ $sel}); the gate can't check it."
n="$(jq -r .number <<<"$pr")" head="$(jq -r .headRefOid <<<"$pr")" base="$(jq -r .baseRefName <<<"$pr")"
repo="$(jq -r '.url | capture("github\\.com/(?<r>[^/]+/[^/]+)/pull/").r' <<<"$pr")"
target="$repo#$n"

if guard_on asks && ! asks="$(bash "$here/asks.sh" check merge "$target" --sha "$head" 2>&1)"; then
  deny "the user's asks put conditions on merging $target that are not met at head ${head:0:7}:
$asks"
fi

guard_on review || allow
default="$(gh api "repos/$repo" --jq .default_branch 2>/dev/null)"
protected="$(gh api "repos/$repo/branches/$base" --jq .protected 2>/dev/null)"
if [ "$base" = "$default" ] || [ "$protected" = true ] || [ -z "$default" ]; then
  mb="$(gh api "repos/$repo/compare/$base...$head" --jq .merge_base_commit.sha 2>/dev/null)"
  patch="$(bash "$here/../review/reviewed.sh" patch "$repo" "$n")"
  review="$(bash "$here/../review/reviewed.sh" check "$repo" "$n" "$head" "$mb" "$patch")" ||
    deny "$target merges into $base (default or protected branch) and has no review of its current head over the whole range since the merge base (${review}). Run /sdlc-kit:review on $target first."
  high="${review##*high:}"
  [ "$high" = 0 ] ||
    deny "$target's review left $high high-severity finding(s) open. Fix them, then review again (/sdlc-kit:review on $target)."
fi
allow
