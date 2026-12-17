#!/usr/bin/env bash
# PostToolUse hook: detect `gh pr create` and suggest the /check-pr skill.
# Reads the PostToolUse JSON payload on stdin. Emits hookSpecificOutput.additionalContext
# instructing Claude to PROMPT the user before launching /check-pr (prompt-first).
# Silent (exit 0, no output) for any command that isn't `gh pr create` or when no PR URL found.

set -euo pipefail

input="$(cat)"

cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // ""' 2>/dev/null || true)"
runtime="${1:-claude}"

# Only act on PR-creation commands.
case "$cmd" in
  *"gh pr create"*) ;;
  *) exit 0 ;;
esac

# tool_response may be a string or an object with stdout/stderr — handle both.
resp="$(printf '%s' "$input" | jq -r '
  if (.tool_response | type) == "string" then .tool_response
  else [.tool_response.stdout, .tool_response.output, .tool_response.stderr]
    | map(select(type == "string")) | join("\n")
  end // ""' 2>/dev/null || true)"

# gh prints the new PR URL to stdout; fall back to scanning the command too.
url_source="$cmd"
if [ "$runtime" = codex ]; then
  jq -e '.tool_response | if type == "object" then (.exit_code // 0) == 0 else true end' <<<"$input" >/dev/null || exit 0
  url_source=""
fi
url="$(printf '%s\n%s' "$url_source" "$resp" \
  | grep -oE 'https://github.com/[^[:space:]"]+/pull/[0-9]+' \
  | head -1 || true)"

[ -z "$url" ] && exit 0

# Unattended runs (factory, stc-mode, agent-team away) drive check-pr themselves; a prompt here would only confuse the run.
# The key comes from the target dir's branch or the command itself (`--head KEY`, `[KEY]` title),
# since in-session workers share the parent session's cwd.
. "$(dirname "$0")/../sdlc/lib.sh"
dir="$(target_dir "$(jq -r '.cwd // "."' <<<"$input")" "$cmd" "")"
for key in $(branch_key "$dir"; head -1 <<<"$cmd" | grep -oE '[A-Z]+-[0-9]+' || true); do
  [ -f "${SDLC_GUARD_DIR:-/tmp/sdlc-guard}/$key.unattended" ] && exit 0
done
[ -n "$(repo_marker "$dir" 'stc-mode-*.run')$(repo_marker "$dir" 'team-*.away')" ] && exit 0

if [ "$runtime" = codex ]; then
  ctx="A new pull request was just opened: ${url}

If the active workflow already calls check-pr, follow that workflow. Otherwise ask the user whether to run the sdlc-kit check-pr skill for this URL. Wait for confirmation before starting it. If you will not launch it, you must still ask and wait for an answer."
else
  ctx="A new pull request was just opened: ${url}

The /check-pr skill watches every CI check on the PR (GitHub Actions or any external provider), fixes failures caused by the PR's diff with the project's own tooling, applies actionable PR review comments, and posts a diagnostic comment for failures it cannot fix. Works with any GitHub repo.

ASK the user whether they want to launch the watchdog for this PR. Only if they say yes, invoke: /check-pr ${url}
Do not launch it without confirmation. If you will not launch /check-pr, you must still ask and wait for an answer."
fi

jq -cn --arg c "$ctx" '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:$c}}'
