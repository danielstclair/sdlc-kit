# create-ticket: file mode

Same flow and gates as `../SKILL.md`; these replace the Jira-specific parts. The ticket is a markdown file at `<repo>/.sdlc/tickets/LOCAL-<n>.md`, so it needs no account, CLI or MCP. Key = `LOCAL-<n>`, the next free number. The repo owner chooses whether `.sdlc/tickets` is committed or gitignored; this skill touches neither `.gitignore` nor git.

Format: frontmatter with `title:` and `status: todo|in-progress|in-review|done`, then the description in the [`template.md`](../template.md) shape.

**Create step 2 — fields:** Title, Description, Type (picks the template variant), the Readiness label as a `labels: ready-for-agent` or `labels: ready-for-human` frontmatter line. Skip project, components, sprint, parent, links and the quarter label; parent and links go in the body's Pointers.

**Create step 3 — preview:** show `Repo`, `Type`, `Title`, `Labels` instead of the Jira header; same reply options.

**Create step 4 — create:** pipe the markdown through `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <repo> new - <<'EOF'` (the ticket text, heredoc closed with `EOF`). It prints the key and fills in `title:` and `status: todo` when the text has none. An existing `.md` file imports with `ticket-file.sh <repo> new <path>`.

**Create step 5 — output:** `Created: LOCAL-<n>`, `File: <repo>/.sdlc/tickets/LOCAL-<n>.md`, `Pick up with: /implement LOCAL-<n> (run from inside <repo>)`.

**Update step 1:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <repo> show <KEY>`; show the same outline.

**Update steps 3 + 5:** edit `<repo>/.sdlc/tickets/<KEY>.md` with the Edit tool, changing only the targeted sections and leaving the frontmatter `status:` as it is. Verify with `ticket-file.sh <repo> show <KEY>`. A status change is `ticket-file.sh <repo> status <KEY> <todo|in-progress|in-review|done>`.

**Update step 6 — output:** `Updated: LOCAL-<n>`, `File: <path>`.

**Errors:** `ticket-file.sh` exits 1 for a missing ticket and 2 for a bad key or status; show its stderr, offer retry or cancel.
