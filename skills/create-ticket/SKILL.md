---
name: create-ticket
description: "Create or update a local markdown, Jira, Linear, GitHub or Sous ticket an agent can pick up cold: context, testable acceptance criteria, test plan, pointers. Labels it ready-for-agent or ready-for-human."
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

# Ticket (file, Jira, Linear, GitHub or Sous)

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Create or update a markdown ticket file under `.sdlc/tickets` (no account needed), a Jira issue via the `acli` CLI, a Linear issue via the Linear MCP, a GitHub issue via `gh`, or a Sous task via the Sous MCP.

**Repo config:** default Jira project and components, Linear team and Sous project come from the sdlc config (`bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/config.sh <repo> '[.jira.project, .jira.components, .linear.team, .sous.project]'`), else from a `Jira project: <KEY>` / `Jira components: <a, b>` / `Linear team: <key>` / `Sous project: <KEY>` line in `AGENTS.md` or `CLAUDE.md`; none → ask the user. **Jira site:** the `Site:` line of `acli jira auth status` (else the `url` from Atlassian MCP `getAccessibleAtlassianResources`); ticket URLs are `https://<site>/browse/<KEY>`.

**Tracker:** run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . [<KEY>]` (the key when updating) — `file`, `jira`, `linear`, `github` or `sous` (env `SDLC_TRACKER`, then a task in a local Sous project, or a `LOCAL-<n>` key with a file in `.sdlc/tickets` (that one beats the env), then `tracker` in the repo’s `.sdlc/config.json` or `.claude/sdlc.json`, then an `Issue tracker:` line in its `AGENTS.md` or `CLAUDE.md`, then `tracker` in the user config, then `jira` when `acli jira auth status` succeeds, else `file`). A Jira/Linear/GitHub issue URL the user gives overrides it. The template, AC/testing rules, quality gate and Create step 1 are the same for all; for file, Linear, GitHub or Sous, read `trackers/<tracker>.md` next to this file and apply it in place of the Jira-specific fields; every tracker's create and update commands live in its `trackers/<tracker>.md`.

**The reader is another agent with none of this session's context.** It will run `/implement KEY` from inside a repo: it reads the description, writes one failing test per acceptance criterion, and `review` later grades the diff against the same criteria. Everything that agent needs must be in the ticket.

File tickets live in `<repo>/.sdlc/tickets/LOCAL-<n>.md`. Users may gitignore `.sdlc/tickets` to keep tickets local or commit it to share them; leave that choice to them.

If any `acli` command fails with an auth error, tell the user to run `! acli jira auth login`. A Linear MCP auth error → `/mcp` → re-auth Linear. A `gh` auth error → `! gh auth login`. A Sous MCP error → `/mcp` → reconnect sous.

---

## Approval

An explicit ask is the approval to write. Do not ask again.

- **Explicit ask:** the user's own words ask to create, file, open, log or update the ticket(s) ("file tickets for X and Y", "add an AC to PROJ-12"). A subagent brief that says the user asked for creation counts.
- **Not an ask:** "draft a ticket", "what would a ticket look like", "write this up so I can review it", or a ticket that only came up as a suggestion.

Write directly, then show the result (Create step 5, Update step 6), unless one of these holds:

| Case | Do |
|------|----|
| No explicit ask | Preview and ask (Create step 3, Update step 4) |
| Update replaces or drops existing ticket text (a description section, an AC, a `T#`, the summary) that this session did not write | Preview the before/after and ask |
| Called from `sdlc` (single or factory gate phase) | Preview and ask: that preview is `sdlc`'s approval for its autonomous run |
| The draft departs from what the user named (another repo, project, scope or issue type) | Add one line to the result: `Changed: <what> — <why>`, and still write it. Departure reverses their intent (drops what they asked for, or targets what they ruled out) → preview and ask |

The quality gate and Readiness pre-checks still run first, and still block: a failure goes to the user (subagent: to its caller) as a checklist, never a guess.

---

## Mode detection

- Ticket key **and** edit/update intent (e.g. "update PROJ-1234", "add an AC to PROJ-1234") → **Update mode**
- Otherwise → **Create mode**. A key mentioned as a parent, epic, or link target is not an update request.

---

## Description template

Draft the description in markdown. Omit optional sections that would be empty.

Use [`template.md`](template.md) next to this file: its sections, in its order. Engineers fill in the same file by hand and pass it as `/sdlc @ticket.md` (it is imported as a `LOCAL-<n>` ticket), so a filled-in template is already a draft: keep its content and only fill gaps.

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
1. **Already implemented?** Grep the repo for the domain concept the ACs describe (its names, routes, messages, config keys). On the file tracker, exclude `.sdlc/tickets` and the ticket's own `<KEY>`: the ticket text describes the concept and would always match. The behavior already exists → show where (file:line).
2. **Previously rejected?** Read `.out-of-scope/*.md` only when that dir exists. Search the tracker (the file tracker has no closed or won't-do state: skip the tracker search) for a closed match on the same terms: Jira `acli jira workitem search --jql "project = <P> AND resolution = \"Won't Do\" AND text ~ \"<terms>\"" --json` (double-quoted, so the apostrophe in `Won't` survives the shell); Linear `list_issues` (`query: <terms>`, `state: canceled`); GitHub `gh issue list --repo <owner/repo> --state closed --search "<terms> reason:not-planned"`; Sous `sous search "<terms>" --project <KEY> --archived` (discarded or archived tasks). A match → show it and why it was dropped.
3. **Bug reproduces?** Bugs only: run the repro through the scoped test command (or the Steps to reproduce command). It passes → the bug isn't shown yet; ask before writing it up.

**Classify**, then label the ticket with the kit-owned label (create the label when the tracker lacks it):
- `factory-ready` is not one of these readiness labels, whatever its name suggests: it is the user's go-ahead for the [software factory](../sdlc/factory.md#the-switch) to run the ticket. Add it only when the user asks for it on that ticket.
- `ready-for-agent`: every AC's behavior is decided, nothing open blocks an AC, and the work stays inside the repo with the access an agent has.
- `ready-for-human`: anything else — a product or design call, access or credentials, coordination outside the repo, or a pre-check hit the user kept. Put the reason in `## Open questions`.

---

## Create mode

### Step 1 — Harvest context

If invoked mid-session, pull from the conversation before asking anything: problem statement, files and paths discussed, decisions and rejected approaches, error messages, links, the repo being worked in, and the test command if one was run.

Then read the repo (Glob/Grep/Read, read-only) to ground the ticket in code, so the implementer and its test author don't start blind:
- Pointers `Files` are optional starting points: confirm each one named exists; add the main ones you found when the user named none.
- Resolve the test command per [`implement/test-command.md`](../implement/test-command.md) (one `detect-commands.sh` call). Scope it to one test file the way that runner expects, run from the package dir in a monorepo; check the scoped command doesn't silently run the whole suite.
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

### Step 3 — Gate, then preview when needed

Run the quality gate. Once it passes, skip to step 4 unless **Approval** calls for a preview. Then show the full preview. Do not truncate the description: the user is approving exactly what the next agent will read.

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

Create it with the tracker's commands: `trackers/<tracker>.md` (Jira: `trackers/jira.md`, **Create**).

### Step 5 — Output

```
Created: <KEY> — <summary>
URL: https://<site>/browse/<KEY>
Labels: <labels>   Parent: <key or none>
Changed: <what> — <why>   (only when the draft departed from the ask)
Pick up with: /implement <KEY> (run from inside <repo>)
```

When created without a preview, end with: `Edit with: update <KEY> …`.

---

## Update mode

### Step 1 — Load existing ticket

Load it with the tracker's commands (Jira: `trackers/jira.md`, **Update: load**). Show the current summary and an outline of the description: section headings, plus AC and T IDs.

### Step 2 — Gather changes

Use what the user already said; otherwise ask. Supported targets:

- **Acceptance criteria**: add / edit / drop by ID
- **Testing**: add / edit / drop by `T#`, or change the test command
- **Any other section**: replace or append
- **Restructure to template**: when the ticket lacks Acceptance criteria, Testing, or Pointers, offer to rewrite the description into the template, keeping existing content
- Summary, labels, type, links

### Step 3 — Edit in place

Change only the targeted sections and leave everything else as fetched. If a section is missing, insert it at its template position. Follow the stable-ID rules, and continue numbering from the highest existing ID. Jira: `trackers/jira.md`, **Update: edit**.

### Step 4 — Gate, then preview when needed

If the update touches the description, run the quality gate on the whole resulting description. On a legacy ticket that fails, that means it has to be brought up to template first, so offer the restructure. Updates that only change summary, labels, type, or links skip the description checks.

Once the gate passes, skip to step 5 unless **Approval** calls for a preview. Then show a before/after of the changed sections only, with the same targeted edit replies as Create mode, and AskUserQuestion: "Update <KEY>?" yes / edit / cancel. Nothing previewed is written before a yes.

### Step 5 — Update

Pass only the changed fields, with the tracker's commands (Jira: `trackers/jira.md`, **Update: write**). Then verify the result by reading it back.

### Step 6 — Output

```
Updated: <KEY>
URL: https://<site>/browse/<KEY>
```

---

## Error handling

If a tracker command exits non-zero, show its stderr and offer retry or cancel.

---

## Unattended

`sdlc` (single and factory gate phase) always previews; in a factory run, `sdlc` loads the ticket and skips this skill. A subagent with no user to ask: explicit ask → write and report; anything **Approval** sends to a preview → return the preview to the caller, write nothing.
