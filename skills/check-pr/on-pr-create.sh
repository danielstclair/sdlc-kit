#!/usr/bin/env bash
# PostToolUse hook: detect `gh pr create` and suggest the /check-pr skill.
# Reads the PostToolUse JSON payload on stdin. Emits hookSpecificOutput.additionalContext
# telling the agent to mention /check-pr in one line, without asking or launching it.
# Silent (exit 0, no output) for any command that isn't `gh pr create` or when no PR URL found.

set -euo pipefail

input="$(cat)"
runtime="${1:-claude}"
noop() {
  [ "$runtime" = agy ] && echo '{}'
  exit 0
}

if [ "$runtime" = agy ]; then
  cmd="$(printf '%s' "$input" | jq -r '.toolCall.args.CommandLine // ""' 2>/dev/null || true)"
else
  cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // ""' 2>/dev/null || true)"
fi

case "$cmd" in
  *"gh pr create"*) ;;
  *) noop ;;
esac

if [ "$runtime" = agy ]; then
  err="$(printf '%s' "$input" | jq -r '.error // ""' 2>/dev/null || true)"
  [ -z "$err" ] || noop
  resp="$(printf '%s' "$input" | jq -r 'if (.result | type) == "string" then .result else "" end' 2>/dev/null || true)"
  [ -n "$resp" ] || noop
  url_source=""
else
  resp="$(printf '%s' "$input" | jq -r '
    if (.tool_response | type) == "string" then .tool_response
    else [.tool_response.stdout, .tool_response.output, .tool_response.stderr]
      | map(select(type == "string")) | join("\n")
    end // ""' 2>/dev/null || true)"
  url_source="$cmd"
  if [ "$runtime" = codex ]; then
    jq -e '.tool_response | if type == "object" then (.exit_code // 0) == 0 else true end' <<<"$input" >/dev/null || noop
    url_source=""
  fi
fi

url="$(printf '%s\n%s' "$url_source" "$resp" \
  | grep -oE 'https://github.com/[^[:space:]"]+/pull/[0-9]+' \
  | head -1 || true)"

[ -z "$url" ] && noop

. "$(dirname "$0")/../sdlc/lib.sh"
if [ "$runtime" = agy ]; then
  cwd="$(jq -r '.cwd // .workspacePaths[0] // "."' <<<"$input" 2>/dev/null || echo .)"
else
  cwd="$(jq -r '.cwd // "."' <<<"$input")"
fi
dir="$(target_dir "$cwd" "$cmd" "")"
for key in $(branch_key "$dir"; head -1 <<<"$cmd" | grep -oE '[A-Z]+-[0-9]+' || true); do
  [ -f "${SDLC_GUARD_DIR:-/tmp/sdlc-guard}/$key.unattended" ] && noop
done
session=""
[ "$runtime" != claude ] || session="$(jq -r '.session_id // ""' <<<"$input")"
[ -n "$(repo_marker "$dir" 'stc-mode-*.run' "$session")$(repo_marker "$dir" 'team-*.away' "$session")" ] && noop

if [ "$runtime" = codex ]; then
  ctx="A new pull request was just opened: ${url}

If the active workflow already calls check-pr, follow that workflow. Otherwise tell the user in one line that the sdlc-kit check-pr skill can watch this PR. Do not ask and do not start it."
else
  ctx="A new pull request was just opened: ${url}

The /check-pr skill watches every CI check on the PR (GitHub Actions or any external provider), fixes failures caused by the PR's diff with the project's own tooling, applies actionable PR review comments, and posts a diagnostic comment for failures it cannot fix. Works with any GitHub repo.

If the active workflow already invokes /check-pr, follow it. Otherwise tell the user in one line: \`/check-pr ${url}\` watches this PR. Do not ask and do not launch it."
fi

if [ "$runtime" = agy ]; then
  jq -cn --arg r "$resp" --arg c "$ctx" '{overwriteResult:($r + "\n\n" + $c)}'
else
  jq -cn --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:$c}}'
fi
