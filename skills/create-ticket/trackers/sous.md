# create-ticket: Sous mode

Same flow and gates as `../SKILL.md`; these replace the Jira-specific parts. Sous MCP tools may be deferred: load them with ToolSearch. Jira-mirrored Sous projects use Jira mode.

**Create step 2 — fields:** Title, Description (→ `notes`), Project (repo config `sous.project`; else, only when the tracker resolved to `sous` via `SDLC_TRACKER` or the repo config, the only local project from `mcp__sous__list_projects` without `jira`; else ask), Type (`task`, `bug`, `feature`, `improvement`; also picks the template variant), Priority / Labels / Module / Due only when the user gives them (names must exist in the project). Parent and links go in the notes' Pointers. Skip components, sprint and the quarter label.

**Create step 3 — preview:** show `Project`, `Type`, `Title`, `Labels`, `Priority` instead of the Jira header; same reply options.

**Create step 4 — create:** one `mcp__sous__create_task` call: `project`, `title`, `notes` (the markdown as-is), plus `type`, `priority`, `labels`, `module`, `due` when set. Read the new `id` from the response.

**Create step 5 — output:** `Created: <KEY>`, `Pick up with: /implement <KEY> (run from inside <repo>)`.

**Update step 1:** `mcp__sous__get_task` (`id: <KEY>`); `notes` is the description. Show the same outline.

**Update steps 3 + 5:** rewrite only the changed sections of the fetched notes, keeping the rest byte-identical, then `mcp__sous__update_task` (`id: <KEY>`, `notes`, plus `title`, `type`, `add_labels`, `remove_labels` as changed). A note that isn't part of the description (a comment) goes in `append_notes` instead. Verify with `get_task`.

**Update step 6 — output:** `Updated: <KEY>`.

**Errors:** a failed Sous call → show the error (it names the fix), offer retry or cancel.
