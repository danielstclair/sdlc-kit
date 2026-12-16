---
name: create-ticket
description: "Create or update a Jira, Linear, GitHub or Sous ticket an agent can pick up cold: context, testable acceptance criteria, test plan, pointers. Labels it ready-for-agent or ready-for-human."
argument-hint: "[\"what to build\" | KEY to update]"
when_to_use:
  - create a jira ticket
  - create a ticket
  - create a jira issue
  - create a linear issue
  - new linear ticket
  - new jira ticket
  - file a ticket
  - open a ticket
  - log a ticket
  - turn this into a ticket
  - write this up as a ticket
  - hand off as a jira ticket
  - update a jira ticket
  - update ticket description
  - edit a jira ticket
  - update jira issue
  - update a linear issue
  - create a github issue
  - create a sous task
  - edit acceptance criteria
---

# Ticket (Jira, Linear, GitHub or Sous)

On Codex, follow the [Codex runtime notes](../codex.md) for tool calls and skill paths.

Create or update a Jira issue via the `acli` CLI, a Linear issue via the Linear MCP, a GitHub issue via `gh`, or a Sous task via the Sous MCP.

**Repo config:** default Jira project and components, Linear team and Sous project come from the repo's `.claude/sdlc.json` (`jq -r ".jira.project, .jira.components, .linear.team, .sous.project" <repo>/.claude/sdlc.json`), else from a `Jira project: <KEY>` / `Jira components: <a, b>` / `Linear team: <key>` / `Sous project: <KEY>` line in `AGENTS.md` or `CLAUDE.md`; none → ask the user. **Jira site:** the `Site:` line of `acli jira auth status` (else the `url` from Atlassian MCP `getAccessibleAtlassianResources`); ticket URLs are `https://<site>/browse/<KEY>`.

**Tracker:** run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . [<KEY>]` (the key when updating) — `jira`, `linear`, `github` or `sous` (env `SDLC_TRACKER`, then a task in a local Sous project, then `tracker` in the repo’s `.claude/sdlc.json`, then an `Issue tracker:` line in its `AGENTS.md` or `CLAUDE.md`, default `jira`). A Jira/Linear/GitHub issue URL the user gives overrides it. The template, AC/testing rules, quality gate and Create step 1 are the same for all; for Linear, GitHub or Sous, read `trackers/<tracker>.md` next to this file and apply it in place of the Jira-specific fields and commands.

**The reader is another agent with none of this session's context.** It will run `/implement KEY` from inside a repo: it reads the description, writes one failing test per acceptance criterion, and `review` later grades the diff against the same criteria. Everything that agent needs must be in the ticket.

If any `acli` command fails with an auth error, tell the user to run `! acli jira auth login`. A Linear MCP auth error → `/mcp` → re-auth Linear. A `gh` auth error → `! gh auth login`. A Sous MCP error → `/mcp` → reconnect sous.

---

## Mode detection

- Ticket key **and** edit/update intent (e.g. "update PROJ-1234", "add an AC to PROJ-1234") → **Update mode**
- Otherwise → **Create mode**. A key mentioned as a parent, epic, or link target is not an update request.

---

## Description template

Draft the description in markdown. Omit optional sections that would be empty.

Use [`template.md`](template.md) next to this file: its sections, in its order. Engineers fill in the same file by hand and pass it as `/sdlc @ticket.md`, so a filled-in template is already a draft: keep its content and only fill gaps.

Variants by issue type:
- **Bug**: replace Goal with `## Steps to reproduce`, `## Expected`, `## Actual`. Include an AC proving the bug is fixed and a regression test.
- **Spike**: ACs are the questions to answer plus the deliverable (doc, ADR, prototype). Testing may be "N/A — research".
- **Epic**: Context, Goal, Pointers, and a `## Child tickets` list. No AC or Testing.

### Acceptance criteria rules

- One behavior per AC. Split "X and Y" into two.
- Observable: no "works correctly", "handles errors", "is fast" without a number.
- If the behavior has a failure path, include at least one negative/edge AC.
- **IDs are stable.** Never renumber. A dropped ID is retired; a new AC takes the next unused number. Same for test IDs (`T#`). Other agents and reviews refer to `AC3` / `T4`.

### Testing rules

- Every AC maps to at least one `T#`.
- Each `T#` names its AC and type in brackets: `[AC2 · integration]`.
- Each non-manual `T#` ends with the test file it belongs in (existing, or new under a dir/name matching `test`, `spec` or `__tests__`), found by reading the repo. The implementer's test author writes exactly there and `deliver` traces the ID in that file.
- `manual` only when no unit/integration level can observe the behavior, and the `T#` says why. A manual `T#` is a checklist item in the PR, not a test.
- Cover happy path plus edge/negative cases per AC where they exist.

---

## Quality gate (blocking)

Run before every preview and after every edit. **Do not create or update while any check fails.** No override.

| Check | Applies to |
|-------|-----------|
| Summary is imperative and specific (`Add retry to order sync`, not `Fix bug`) | all |
| Repo named in Pointers | all |
| Context and Goal (or Bug repro/expected/actual) present | all |
| ≥1 AC; each has an ID, Given/When/Then, and Verified by | all except Epic |
| Every AC maps to ≥1 `T#` | all except Epic |
| Every non-manual `T#` names its test file (existing, or new per the repo's test naming); every manual one says why | all except Epic, Spike |
| Test command is a real script/target of the repo (`package.json`, `CLAUDE.md`, `pom.xml`, …), not "TBD" | all except Epic, Spike |
| Every Pointers `Files` entry and every existing `T#` test file exists in the repo | when the repo is checked out |
| Readiness pre-checks ran and the ticket is classified `ready-for-agent` or `ready-for-human` (with the reason) | all except Epic |
| No "as discussed" / "see thread" / "per Slack" without a link | all |
| No team jargon or acronyms left undefined | all |

On failure, show the failed checks as a checklist and ask the user for the missing pieces. **Never invent ACs or tests** to pass the gate. You may propose candidates for the user to accept, but label them as proposals.

---

## Readiness

Run in Create step 1, and from `sdlc` check mode on an existing ticket. Not for Epics. Read-only apart from the label.

**Pre-checks** — each hit goes to the user (AskUserQuestion) before going on:
1. **Already implemented?** Grep the repo for the domain concept the ACs describe (its names, routes, messages, config keys). The behavior already exists → show where (file:line).
2. **Previously rejected?** Read `.out-of-scope/*.md` only when that dir exists. Search the tracker for a closed match on the same terms: Jira `acli jira workitem search --jql "project = <P> AND resolution = \"Won't Do\" AND text ~ \"<terms>\"" --json` (double-quoted, so the apostrophe in `Won't` survives the shell); Linear `list_issues` (`query: <terms>`, `state: canceled`); GitHub `gh issue list --repo <owner/repo> --state closed --search "<terms> reason:not-planned"`. A match → show it and why it was dropped.
3. **Bug reproduces?** Bugs only: run the repro through the scoped test command (or the Steps to reproduce command). It passes → the bug isn't shown yet; ask before writing it up.

**Classify**, then label the ticket with the kit-owned label (create the label when the tracker lacks it):
- `ready-for-agent`: every AC's behavior is decided, nothing open blocks an AC, and the work stays inside the repo with the access an agent has.
- `ready-for-human`: anything else — a product or design call, access or credentials, coordination outside the repo, or a pre-check hit the user kept. Put the reason in `## Open questions`.

---

## Create mode

### Step 1 — Harvest context

If invoked mid-session, pull from the conversation before asking anything: problem statement, files and paths discussed, decisions and rejected approaches, error messages, links, the repo being worked in, and the test command if one was run.

Then read the repo (Glob/Grep/Read, read-only) to ground the ticket in code, so the implementer and its test author don't start blind:
- Pointers `Files` are optional starting points: confirm each one named exists; add the main ones you found when the user named none.
- Resolve the test command (`AGENTS.md`/`CLAUDE.md`, then the build manifest: `package.json` scripts, `Makefile`, `pyproject.toml`, `pom.xml`, `build.gradle`, `Cargo.toml`, …). Scope it to one test file the way that runner expects, run from the package dir in a monorepo; check the scoped command doesn't silently run the whole suite.
- Find the existing test file nearest each pointer (same dir, `__tests__/`, `*.test.*`, `*.spec.*`) to name in each `T#`; note the test runner's conventions.
- Draft `## Interface` from the exported names the ACs touch.

Code answers *where* and *how it is tested*; it never answers *what* the behavior should be. Gaps in behavior → ask the user (AskUserQuestion); never invent ACs.

Then run **Readiness** (pre-checks, then classify). Its label joins the Labels field in step 2.

### Step 2 — Gather fields

Use values already provided; only ask for what's missing.

| Field | Required | Default |
|-------|----------|---------|
| Summary | Yes | — |
| Description (template above) | Yes | — |
| Issue type | No | Task |
| Project key | No | repo config `jira.project`; none → ask |
| Parent / Epic key | No | _(none)_ |
| Components | Yes (Epic/Story/Task) when the project has components | the project component matching the repo or app name (or `jira.components` in repo config); no match → ask |
| Sprint | No | the parent epic's active sprint when the parent is a current epic, even if Backlog |
| Labels | Readiness label: yes | the Readiness label, plus the label convention recent project tickets follow (e.g. a quarter label like `Q2-2026`) |
| Links | No | _(none)_ — e.g. `blocks PROJ-12`, `is blocked by PROJ-9`, `relates to PROJ-40` |

Issue type is passed by name (e.g. `Task`, `Bug`, `Story`, `Epic`, `Spike`). Derive a quarter label from today's date in the same calendar (fiscal or not) that recent tickets' labels use.

Boards often filter on components, so every Epic/Story/Task gets one when the project defines any. Valid names: `listJiraProjectComponents` (Atlassian MCP `discover`). Sprint is a custom field whose id varies per site: find the field named `Sprint` (`getJiraIssueTypeMetaWithFields`, or `acli jira workitem view <KEY> --fields '*all' --json` on an existing ticket in the parent epic) and read the active sprint's id from that ticket.

### Step 3 — Gate, then preview

Run the quality gate. Once it passes, show the full preview. Do not truncate the description: the user is approving exactly what the next agent will read.

```
Ready to create:

  Project:  <project>
  Type:     Task
  Summary:  <summary>
  Labels:   <labels or none>
  Components: <components>
  Sprint:   <sprint name or none>
  Parent:   <key or none>
  Links:    <links or none>

<full markdown description>

Reply: yes / cancel / edit <field> / add AC / edit AC<n> / drop AC<n> / add test / edit T<n> / drop T<n>
```

Then AskUserQuestion: "Create this ticket?" yes / edit / cancel. `edit` → take the targeted-edit reply above. Apply targeted edits to just that item, following the stable-ID rules. Re-run the gate and re-show the preview after each edit. On "cancel", stop.

### Step 4 — Create

Convert the markdown description to Atlassian Document Format (ADF) JSON, write it to a `.json` temp file in the scratchpad directory, and pass it with `--description-file`. acli does not render markdown, so build the ADF nodes yourself:

| Markdown | ADF node |
|----------|----------|
| paragraph | `{"type":"paragraph","content":[...text]}` |
| `## Heading` | `{"type":"heading","attrs":{"level":2},"content":[...]}` |
| `- item` | `bulletList` → `listItem` → `paragraph` |
| `1. item` | `orderedList` → `listItem` → `paragraph` |
| `**bold**` / `*italic*` / `` `code` `` | text with `"marks":[{"type":"strong"}]` / `em` / `code` |
| `[text](url)` | text with `"marks":[{"type":"link","attrs":{"href":"url"}}]` |
| fenced code | `{"type":"codeBlock","attrs":{"language":"ts"},"content":[{"type":"text","text":"..."}]}` |

Render each `AC<n> — ...` and `T<n> [...] ...` line as its own paragraph with the ID in `strong`, followed by its bullet list (for ACs). Keep the `[AC<n> · type]` tag and the trailing file path as plain text (file in `code`): `fetch-ticket` echoes these lines verbatim and `deliver` matches the IDs. This keeps each item a separate node, which makes targeted updates possible.

Example:

```json
{
  "type": "doc",
  "version": 1,
  "content": [
    { "type": "heading", "attrs": { "level": 2 }, "content": [{ "type": "text", "text": "Acceptance criteria" }] },
    { "type": "paragraph", "content": [
      { "type": "text", "text": "AC1", "marks": [{ "type": "strong" }] },
      { "type": "text", "text": " — Retries failed order sync up to 3 times" }
    ]},
    { "type": "bulletList", "content": [
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "Given the sync endpoint returns 503" }] }] },
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "When an order sync runs" }] }] },
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "Then it retries 3 times before marking the order failed" }] }] },
      { "type": "listItem", "content": [{ "type": "paragraph", "content": [{ "type": "text", "text": "Verified by: unit — retry count and final status" }] }] }
    ]}
  ]
}
```

Run `python3 -m json.tool <tmpfile>` before calling acli to catch invalid JSON.

```bash
acli jira workitem create \
  --project "<project>" \
  --type "<type>" \
  --summary "<summary>" \
  --label "<labels>" \
  --parent "<parent-key>" \
  --description-file "<tmpfile>" \
  --json
```

Omit `--parent` / `--label` when not set. Read the new key from the JSON output.

acli can't set components or sprint, so set them right after with the Atlassian MCP's `editJiraIssue` tool (its full name depends on how the server is connected; ToolSearch `editJiraIssue`):

```json
{ "components": [{ "name": "<component>" }], "<sprint field id>": <sprint id> }
```

Omit the sprint field when no sprint applies.

For each link, run (outward = the issue the verb applies from, e.g. `NEW blocks PROJ-12` → `--out NEW --in PROJ-12`):

```bash
acli jira workitem link create --out "<outward-key>" --in "<inward-key>" --type "<Blocks|Relates|...>" --yes
```

If unsure of the type name, list valid ones with `acli jira workitem link type`.

### Step 5 — Output

```
Created: <KEY>
URL: https://<site>/browse/<KEY>
Pick up with: /implement <KEY> (run from inside <repo>)
```

---

## Update mode

### Step 1 — Load existing ticket

To read it: `acli jira workitem view <KEY> --fields summary,description,labels --json | jq -r -f ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/adf.jq` (markdown; never write your own ADF flattener). Fetch the raw `--json` (ADF) only when step 3 edits it. Show the current summary and an outline of the description: section headings, plus AC and T IDs.

### Step 2 — Gather changes

Use what the user already said; otherwise ask. Supported targets:

- **Acceptance criteria**: add / edit / drop by ID
- **Testing**: add / edit / drop by `T#`, or change the test command
- **Any other section**: replace or append
- **Restructure to template**: when the ticket lacks Acceptance criteria, Testing, or Pointers, offer to rewrite the description into the template, keeping existing content
- Summary, labels, type, links

### Step 3 — Edit the ADF in place

For section edits, change only that section: find the `heading` node whose text matches the section, then replace the nodes between it and the next `heading`. Leave every other node as fetched. If the section is missing, insert it at its template position. Follow the stable-ID rules, and continue numbering from the highest existing ID.

### Step 4 — Gate, then preview

If the update touches the description, run the quality gate on the whole resulting description. On a legacy ticket that fails, that means it has to be brought up to template first, so offer the restructure. Updates that only change summary, labels, type, or links skip the description checks.

Show a before/after of the changed sections only, with the same targeted edit replies as Create mode. Then AskUserQuestion: "Update <KEY>?" yes / edit / cancel. Nothing is written to the ticket before a yes.

### Step 5 — Update

Pass only the changed fields. `--yes` is required to skip the interactive prompt.

```bash
acli jira workitem edit --key "<KEY>" --yes \
  --summary "<summary>" \
  --description-file "<tmpfile>" \
  --labels "<labels>" \
  --remove-labels "<labels>" \
  --type "<type>"
```

The description file holds the full edited ADF document. Validate it with `python3 -m json.tool` first. To add labels without losing existing ones, pass the existing labels along with the new ones in `--labels`. Then verify the result with `view`.

### Step 6 — Output

```
Updated: <KEY>
URL: https://<site>/browse/<KEY>
```

---

## Error handling

If `acli` exits non-zero, show its stderr and offer retry or cancel.

---

## Unattended

Never reached unattended: `sdlc` (single and factory mode) runs the preview as its human gate before anything runs autonomously, and `stc-mode` hands a ticket task to this skill before its own gate, attended. In a factory run, `sdlc` loads the ticket and skips this skill entirely.
