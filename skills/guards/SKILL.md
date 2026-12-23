---
name: guards
description: "Show the sdlc-kit guards or switch them on and off, one by one or all at once: asks, review, merge, pr, push, rebase, files, rules. Only when the user asks; never to get past a denial."
when_to_use:
  - /guards
  - turn the guards off
  - turn on the review guard
  - which guards are on
argument-hint: "[on|off <guard…|all> | reset]"
allowed-tools: Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/guards/guards.sh:*)
---

# guards — the switchboard

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Run the one command that matches the request, then show the table it prints:

- `bash ${CLAUDE_PLUGIN_ROOT}/skills/guards/guards.sh` — what is on
- `bash ${CLAUDE_PLUGIN_ROOT}/skills/guards/guards.sh on <guard…|all>`
- `bash ${CLAUDE_PLUGIN_ROOT}/skills/guards/guards.sh off <guard…|all>`
- `bash ${CLAUDE_PLUGIN_ROOT}/skills/guards/guards.sh reset` — back to the defaults

| Guard | Applies | Default | Blocks |
|---|---|---|---|
| `asks` | every session | off | a PR merge while a condition in the [asks ledger](../sdlc/SKILL.md#asks) is unmet |
| `review` | every session | off | a merge into the default or a protected branch with no review of the current change, or with high findings open |
| `merge` | unattended runs | on | merging a PR |
| `pr` | `agent-team --away` | on | opening a PR |
| `push` | unattended runs | on | force pushes and pushes to a base branch; in `agent-team --away`, any push |
| `rebase` | unattended runs | on | rebasing |
| `files` | unattended runs | on | edits to `.env*` and CI workflows |
| `rules` | unattended runs | on | what the repo's own `.claude/settings.json` Bash `deny`/`ask` rules cover |

Unattended runs are factory runs, `/sdlc chain` and `agent-team --away`. With none armed, only `asks` and `review` can block anything. A switch is machine-wide and applies from the next tool call, in every session.

**Only the user switches a guard off.** After a denial, stop and report it; never offer to switch the guard off to get past it. While a run is armed, `off` and `reset` are denied in its session: the user runs the command in their own terminal, or from another session.
