# create-ticket: Linear mode

Same flow and gates as `../SKILL.md`; these replace the Jira-specific parts. Linear MCP tools may be deferred: load them with ToolSearch. Pass markdown with real newlines, never `\n` escapes.

**Create step 2 — fields:**

| Field | Required | Default |
|-------|----------|---------|
| Title (= Summary) | Yes | — |
| Description (template in `../SKILL.md`) | Yes | — |
| Team | No | repo config `linear.team`; else the only team (`list_teams`); else ask |
| Type | No | Task — Linear has no issue types: the type only picks the template variant. Bug → add label `Bug` when the team has it (`list_issue_labels`) |
| Parent | No | _(none)_ → `parentId`. An Epic is a parent issue whose sub-issues are its child tickets |
| Project / Cycle / Labels | No | _(none)_ — set only when the user gives them; the Readiness label always (`create_issue_label` when the team lacks it) |
| Links | No | _(none)_ → `blocks` / `blockedBy` / `relatedTo` |

Skip components, sprint, and the quarter label (Jira-only).

**Create step 3 — preview:** show `Team`, `Type`, `Title`, `Labels`, `Project`, `Cycle`, `Parent`, `Links` instead of the Jira header; same reply options.

**Create step 4 — create:** one `mcp__linear-server__save_issue` call (no `id`): `team`, `title`, `description` (the markdown as-is; no ADF), plus `parentId`, `project`, `cycle`, `labels`, `blocks`, `blockedBy`, `relatedTo` when set. Read the new `identifier` and `url` from the response.

**Create step 5 — output:** `Created: <KEY>`, `URL: <url>`, `Pick up with: /implement <KEY> (run from inside <repo>)`.

**Update step 1:** `get_issue` (`id: <KEY>`, `includeRelations: true`); the description is markdown. Show the same outline.

**Update steps 3 + 5:** edit with `save_issue` (`id: <KEY>`) passing only changed fields. Section edits use `patch` with `replace_range` (`from`: the section's `## Heading` line, `to`: the next `## ` heading) so the rest stays byte-identical; a missing section → `insert_before` the next template section's heading. Summary → `title`; labels → `addLabels` / `removeLabels`; links → `blocks` / `blockedBy` / `relatedTo` (and their `remove*`). Verify with `get_issue`.

**Update step 6 — output:** `Updated: <KEY>`, `URL: <url>`.

**Errors:** a failed `save_issue` → show the error, offer retry or cancel.
