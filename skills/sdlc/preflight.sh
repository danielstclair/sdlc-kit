#!/usr/bin/env bash
# sdlc phase 0: tooling checks in one call. Prints one line per check; exits 1 if any FAIL.
#   preflight.sh [<repo dir>] [<KEY>]          → checks for that repo (default: cwd; subagents' cwd resets, so pass it)
#   preflight.sh match '<rule>' '<command>'    → prints the command and exits 0 if the Bash rule matches it
set -uo pipefail
. "$(dirname "$0")/lib.sh"

if [ "${1:-}" = match ]; then
  rule=$2; body=${rule#Bash(}; body=${body%)}
  [ "$body" != "$rule" ] && rule_matches "$body" "$3" && { echo "$3"; exit 0; }
  exit 1
fi

dir="${1:-$PWD}"
fail=0
ok()   { printf 'OK    %s\n' "$1"; }
info() { printf 'INFO  %s\n' "$1"; }
warn() { printf 'WARN  %s — %s\n' "$1" "$2"; }
die()  { printf 'FAIL  %s — fix: %s\n' "$1" "$2"; fail=1; }

top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" && ok "git repo $top" || die "$dir is not a git repo" "pass the target repo dir"
gh auth status >/dev/null 2>&1 && ok "gh auth" || die "gh not authed" "! gh auth login"
command -v jq >/dev/null && ok "jq" || die "jq not on PATH" "brew install jq"
while IFS= read -r config; do
  [ -n "$config" ] || continue
  jq -e 'type == "object"
    and (.tracker == null or (.tracker | type == "string" and (ascii_downcase | IN("jira","linear","github","sous","file"))))
    and ((.github.project // "o/1") | type == "string" and test("^[^/]+/[0-9]+$"))
    and (.worktree == null or (.worktree | type == "object" and all(to_entries[]; .key == "env_files" and (.value | type == "boolean"))))
    and (.skills == null or (.skills | type == "object" and all(to_entries[]; (.key | IN("plan","tdd","pr","review")) and (.value | type == "string" and length > 0))))
    and (.commands == null or (.commands | type == "object" and all(to_entries[]; (.key | IN("test","lint","typecheck","build","retest")) and (.value | type == "string" and length > 0))))' "$config" >/dev/null 2>&1 \
    && ok "config $config" || die "$config is invalid" "valid JSON with tracker one of jira, linear, github, sous, file; github.project as owner/number; worktree only env_files, true or false; skills only plan, tdd, pr, review, each a non-empty skill name or builtin; commands only test, lint, typecheck, build, retest, each a non-empty command"
done < <(bash "$(dirname "$0")/config.sh" files "${top:-$dir}")
read -r tracker tracker_source < <(bash "$(dirname "$0")/tracker.sh" --source "$dir" "${2:-}")
info "tracker: $tracker ($tracker_source)"
if [ "$tracker" = file ] && [ "$tracker_source" = default ] && [ -n "${2:-}" ] && [[ ! ${2:-} =~ ^LOCAL-[0-9]+$ ]]; then
  die "$2 is not a file ticket, and no tracker is configured or signed in" "! acli jira auth login, or set SDLC_TRACKER, tracker in .sdlc/config.json, or an Issue tracker: line in AGENTS.md or CLAUDE.md"
elif [ "$tracker" = file ] && [[ ${2:-} =~ ^LOCAL-[0-9]+$ ]] && [ ! -f "$(main_checkout "${top:-$dir}")/.sdlc/tickets/$2.md" ]; then
  die "$2 has no ticket file in .sdlc/tickets" "bash skills/sdlc/ticket-file.sh <repo> new <file.md> creates one, or pass an existing LOCAL-<n>"
elif [ "$tracker" = file ]; then
  ok "tracker: file (local tickets in .sdlc/tickets)"
elif [ "$tracker" = linear ]; then
  ok "tracker: linear (Linear MCP auth is checked by sdlc phase 0 step 2)"
elif [ "$tracker" = github ]; then
  ok "tracker: github (uses gh auth)"
elif [ "$tracker" = sous ]; then
  sous_bin=$(command -v sous || ls "$HOME/Applications/Sous.app/Contents/Helpers/sous" /Applications/Sous.app/Contents/Helpers/sous 2>/dev/null | head -1)
  [ -n "$sous_bin" ] && "$sous_bin" projects >/dev/null 2>&1 && ok "tracker: sous" || die "sous CLI missing or failing" "install Sous.app or put sous on PATH"
elif [ "$tracker_source" = acli ]; then
  ok "acli jira auth"
else
  acli jira auth status >/dev/null 2>&1 && ok "acli jira auth" || die "acli not authed" "! acli jira auth login"
fi

for f in "$HOME/.claude/settings.json" "${top:-$dir}/.claude/settings.json" "${top:-$dir}/.claude/settings.local.json"; do
  [ -f "$f" ] || continue
  [ "$(jq -r '.permissions.defaultMode // empty' "$f" 2>/dev/null)" = plan ] \
    && warn "defaultMode: plan in $f" "harmless once the session has left plan mode"
done

repo="${top:-$dir}/.claude/settings.json"
if [ -f "$repo" ]; then
  rules=$(jq -r '[(.permissions.deny // [])[], (.permissions.ask // [])[] | select(startswith("Bash("))] | join(", ")' "$repo" 2>/dev/null)
  [ -n "$rules" ] && info "repo Bash deny/ask rules (factory runs: guard.sh enforces them, ask → a prompt for you): $rules"
fi

plugin_root="$(cd "$(dirname "$0")/../.." && pwd)"
running="$(jq -r '.version // empty' "$plugin_root/.claude-plugin/plugin.json" 2>/dev/null)"
source_repo="$(jq -r '."sdlc-kit".source.repo // empty' "$HOME/.claude/plugins/known_marketplaces.json" 2>/dev/null)"
if [ -n "$running" ] && [ -n "$source_repo" ]; then
  latest="$(gh api "repos/$source_repo/contents/.claude-plugin/plugin.json" --jq .content 2>/dev/null | base64 -d 2>/dev/null | jq -r '.version // empty' 2>/dev/null)"
  [ -n "$latest" ] && [ "$latest" != "$running" ] \
    && warn "sdlc-kit $running is running, $latest is published" "claude plugin marketplace update sdlc-kit && claude plugin update sdlc-kit@sdlc-kit"
fi
exit $fail
