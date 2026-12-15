# create-ticket: GitHub mode

Same flow and gates as `../SKILL.md`; these replace the Jira-specific parts. Key = `GH-<number>` in the current repo (`gh repo view --json nameWithOwner --jq .nameWithOwner`) unless the user names one; the body is the markdown as-is.

**Create step 2 — fields:** Title, Description, Type (picks the template variant; Bug → label `bug` when the repo has it, `gh label list --json name --jq '.[].name'`), the Readiness label (`gh label create <name> --repo <owner/repo>` when missing), Labels / Assignees / Milestone only when the user gives them. Parent and links go in the body's Pointers as `Parent: #N`, `Blocked by #N`, `Relates to #N`. Skip components, sprint and the quarter label.

**Create step 3 — preview:** show `Repo`, `Type`, `Title`, `Labels`, `Links` instead of the Jira header; same reply options.

**Create step 4 — create:** `gh issue create --repo <owner/repo> --title "<title>" --body-file - --label "<labels>" <<'EOF'` with the markdown body. It prints the issue URL; key = `GH-<number from the URL>`.

**Create step 5 — output:** `Created: GH-<n>`, `URL: <url>`, `Pick up with: /implement GH-<n> (run from inside <repo>)`.

**Update step 1:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/gh-issue.sh <ref>`; show the same outline.

**Update steps 3 + 5:** rewrite only the changed sections of the fetched body, keeping the rest byte-identical, then `gh issue edit <n> --repo <owner/repo> --body-file - <<'EOF'` (plus `--title`, `--add-label`, `--remove-label` as changed). Verify with `gh-issue.sh`.

**Update step 6 — output:** `Updated: GH-<n>`, `URL: <url>`.

**Errors:** `gh` exits non-zero → show its stderr, offer retry or cancel.
