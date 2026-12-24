---
name: fetch-ticket
description: "Fetch one local file, Jira, Linear, GitHub or Sous ticket and distill it (summary, acceptance criteria, comments, links) into the conversation. Read-only unless called with --start (implement does), which also moves a not-started ticket to In Progress."
argument-hint: "[KEY | #42 | owner/repo#42 | ticket URL] [--start]"
---

# Fetch a Ticket (file, Jira, Linear, GitHub or Sous)

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

**Arguments:** `$ARGUMENTS` — a ticket key (`[A-Z]+-\d+`; file tickets are `LOCAL-<n>`; GitHub issues are `GH-<n>`), a GitHub ref (`#42`, `owner/repo#42`), or a Jira/Linear/GitHub issue URL. Missing → the first such key in `git branch --show-current`. Still none, or malformed → ask for a valid key. `--start` → also run step 2; without it the ticket is only read (a user asking to read or summarize a ticket never changes its status).

| Name | Value |
|------|-------|
| `ATLASSIAN_CLOUD_ID` | `id` from Atlassian MCP `getAccessibleAtlassianResources`: the site matching the ticket URL, else the `Site:` of `acli jira auth status`, else the only one |

## Tracker

A `linear.app/…/issue/<KEY>/…` URL → **Linear**; an `atlassian.net/browse/<KEY>` URL → **Jira**; a `github.com/…/issues/<n>` URL, `GH-<n>`, `#<n>` or `owner/repo#<n>` → **GitHub**. Otherwise run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . <KEY>` — it prints `file`, `linear`, `github`, `sous` or `jira` (a `LOCAL-<n>` key with a file in `.sdlc/tickets`, then env `SDLC_TRACKER`, then a task in a local Sous project, then `tracker` in the repo’s `.sdlc/config.json` or `.claude/sdlc.json`, then an `Issue tracker:` line in its `AGENTS.md` or `CLAUDE.md`, then `tracker` in the user config, then `jira` when `acli jira auth status` succeeds, else `file`). MCP tools may be deferred: load them with ToolSearch before calling them missing.

## Steps

### 1. Fetch

- **File:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <repo> show <KEY>` — the ticket markdown with its `title:` and `status:` frontmatter; there are no comments. Exit 1 → no such ticket, say so and stop.
- **Jira:** `getJiraIssue` (`cloudId: ATLASSIAN_CLOUD_ID`, `issueIdOrKey: <KEY>`, `responseContentFormat: "markdown"`). MCP unavailable → `acli jira workitem view <KEY> --fields summary,description,labels,comment,issuelinks --json | jq -r -f ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/adf.jq` (renders the ADF description as markdown; never write your own ADF flattener).
- **GitHub:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/gh-issue.sh <ref>` — one call, compact markdown (key `GH-<n>`, state, labels, assignees, body, last 20 comments trimmed). Issue lives in the current repo unless the ref names one. Never fetch it as raw JSON.
- **Linear:** `mcp__linear-server__get_issue` (`id: <KEY>`, `includeRelations: true`), then `mcp__linear-server__list_comments` (`issueId: <KEY>`). Description is already markdown. Pass embedded images to `extract_images` only when they carry requirements (mockups, screenshots).
- **Sous:** `mcp__sous__get_task` (`id: <KEY>`). `notes` is the description (markdown); `history` stands in for comments; `pull_requests` lists linked PRs.

Distill, don't dump:
- Summary and description
- Acceptance criteria (description body or subtasks / sub-issues)
- Comments (clarifications, design decisions)
- Linked issues (blockers, relates-to)
- Attachments (Figma links, screenshots)

Done when a short summary of what the ticket requires is echoed, with every `AC<n>` and `T<n>` line **verbatim** (IDs, `[AC<n> · type]` tags, `Verified by`), since `implement`'s test author and `deliver`'s AC trace match on those exact IDs.

### 2. Status (only with `--start`)

Branch on the ticket's current status category (Jira status category / Linear `statusType` / Sous `status` / file `status:` frontmatter, where `todo` is not started, `in-progress` and `in-review` are started, `done` is done). **GitHub** has only open/closed: open and not assigned to you → `gh issue edit <n> --repo <owner/repo> --add-assignee @me` (that is its In Progress), then `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/board.sh <repo dir> move GH-<n> start` (moves its card when the repo has a [board](../../docs/reference.md#github-projects); a failure is a note, never a stop); closed → ask before `gh issue reopen`.

- `new` / `backlog`, `unstarted`, `todo` (To Do: Backlog, Ready for Work, Selected, etc.) → move to **In Progress** without asking. Starting work on a not-started ticket means it is in progress.
- `indeterminate` / `started` / `doing` (already in progress) → skip.
- `done` / `completed`, `canceled` (reopening finished work) → ask (AskUserQuestion: "<KEY> is <status>. Move to In Progress?" yes / no) and move on a yes only.

To move:
- **Jira:** read transitions (`getTransitionsForJiraIssue`) and apply (`transitionJiraIssue`, by transition **id**) the one whose target status category is `indeterminate` (in progress). Transition and status names vary per project (e.g. transition "Start Progress" → status "In Work"), so pick from the listed transitions by target status category, never a hard-coded name. With acli: `acli jira workitem transition --key <KEY> --status "<that target status name>" --yes`.
- **Linear:** `list_issue_statuses` (`team`: the issue's team) and pick the status of type `started` named "In Progress" (none → the first `started` one); apply with `save_issue` (`id: <KEY>`, `state: <status id>`).
- **Sous:** `mcp__sous__update_task` (`id: <KEY>`, `status: doing`).
- **File:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <repo> status <KEY> in-progress`.

## Unattended

Unattended = inside an [unattended run](../sdlc/autonomous.md#unattended-runs) past its gate. Step 2 asks nothing: move to In Progress from any status except `done` / `completed` / `canceled`.
