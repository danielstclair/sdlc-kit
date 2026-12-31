---
name: pr-feedback
description: "Address PR review comments, bot or human: verify each against the code, one gate on the verdict table, apply the approved ones via implement, push, and reply on the PR. Also run by check-pr."
argument-hint: "[PR number | PR URL | KEY] [--dir <checkout>]"
when_to_use:
  - address PR feedback
  - address PR comments
  - respond to PR review
  - fix PR review issues
  - handle PR review comments
  - PR feedback workflow
  - apply PR feedback
---

# PR Feedback Workflow

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Receive and interpret PR review feedback: fetch it, verify it is accurate, get one approval, then hand the accepted items to `implement` and push.

External feedback is a suggestion to verify, not an order. Bots and humans are treated the same; a `CHANGES_REQUESTED` review raises priority but never skips verification.

**Arguments:** $ARGUMENTS — first match wins:
- a PR URL (`https://github.com/<owner>/<repo>/pull/<n>`) or bare number
- a ticket key (`[A-Z]+-\d+`, Jira, Linear or Sous; file ticket `LOCAL-<n>`; GitHub issue `GH-<n>`)
- nothing → the current branch's PR

`--dir <checkout>` (check-pr passes its `REPO_DIR`) names the checkout to work in. Without it, `DIR` = `git rev-parse --show-toplevel`. Every git command below runs as `git -C <DIR> …`: a caller's cwd is often not the checkout.

One human gate: the **verdict table** (step 4), only when a human authored an item. Everything after it runs unprompted.

## Constants

| Name | Value |
|------|-------|
| `ATLASSIAN_CLOUD_ID` | `id` from Atlassian MCP `getAccessibleAtlassianResources` whose `url` matches the `Site:` of `acli jira auth status` (only one site → that one); Jira only |

## Steps

Follow in order. Stop and report whenever a precondition fails.

### 1. Identify the Pull Request

#### 1a. PR URL or number given

URL → extract `OWNER`, `REPO`, `PR`. Bare number → `PR=$ARG`, repo from `gh repo view --json nameWithOwner --jq .nameWithOwner`. Skip 1b–1c.

#### 1b. Resolve PR from ticket (Haiku subagent — only if a ticket ID was given)

Tracker = `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . <TICKET_ID>` (`jira` | `linear` | `github` | `sous` | `file`). **File:** skip the subagent — a file ticket has no PR link, so the PR is the open one of branch `<TICKET_ID>`: `gh pr list --repo <owner/repo> --head <TICKET_ID> --state open --json number --jq '.[0].number'`. **GitHub:** skip the subagent — `gh pr list --repo <owner/repo> --state open --limit 100 --json number,headRefName,body --jq '.[] | select((.headRefName | test("GH-<n>\\b"; "i")) or (.body | test("(?i)(close[sd]?|fix(e[sd])?|resolve[sd]?) #<n>\\b"))) | .number'`. **Linear:** skip the subagent — call `mcp__linear-server__get_issue` (`id: <TICKET_ID>`, `fields: ["attachments", "gitBranchName", "status"]`) and take the GitHub PR from its attachments, else the open PR of branch `<TICKET_ID>` or `gitBranchName`. **Sous:** skip the subagent — `mcp__sous__list_pull_requests` (`task: <TICKET_ID>`, `open: true`); one → its `repo` and `number`, several → ask. **Jira:** as below.

Spawn a subagent (`subagent_type: "general-purpose"`, `model: "haiku"`, description `"Fetch Jira ticket PR link"`) with:

  > You are a Jira fetch agent. Use the Atlassian MCP to fetch the ticket and return the linked PR info.
  >
  > Ticket ID: `<TICKET_ID>`
  >
  > 1. Call `getJiraIssue` with `cloudId: "<ATLASSIAN_CLOUD_ID>"`, `issueIdOrKey: "<TICKET_ID>"`, `responseContentFormat: "markdown"`
  > 2. Return ONLY: **PR URL(s)**, **Branch name**, **Ticket status**

Extract the PR from the URL, or from the branch's open PR. Nothing found → fall through to 1c.

#### 1c. Current branch's PR

`gh pr view --json number --jq .number`

#### 1d. Preconditions

```bash
gh pr view ${PR} --repo ${OWNER}/${REPO} --json title,headRefName,baseRefName,state
```

`git -C <DIR> rev-parse --abbrev-ref HEAD` must equal `headRefName`, and `git -C <DIR> status --porcelain -- ':(top,exclude).sdlc'` must be empty. Otherwise **stop** and report — changes are made and pushed from this checkout. `<base>` = `baseRefName`.

### 2. Fetch feedback (Sonnet subagent)

Spawn a subagent (`subagent_type: "general-purpose"`, `model: "sonnet"`, description `"Fetch unresolved PR feedback"`). Extraction only — no judging. Prompt:

  > You are a PR feedback extraction agent. Fetch and structure all open review feedback. Do not judge it.
  >
  > PR: `<PR>`, Repo: `<OWNER>/<REPO>`
  >
  > 1. Unresolved inline review threads — read the **whole thread**; later replies may clarify, retract, or change the ask:
  >    ```bash
  >    gh api graphql -f query='
  >      query($owner:String!,$repo:String!,$pr:Int!){
  >        repository(owner:$owner,name:$repo){
  >          pullRequest(number:$pr){
  >            reviewThreads(first:100){ nodes {
  >              isResolved
  >              comments(first:50){ nodes { databaseId body path originalLine diffHunk author { login __typename } } }
  >            }}
  >          }
  >        }
  >      }' -f owner=<OWNER> -f repo=<REPO> -F pr=<PR> \
  >      --jq '.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false)'
  >    ```
  > 2. Review bodies and states: `gh api repos/<OWNER>/<REPO>/pulls/<PR>/reviews --jq '.[] | select(.body != "" or .state == "CHANGES_REQUESTED") | {id, state, body, user: .user.login, type: .user.type}'`
  > 3. General conversation comments: `gh pr view <PR> --repo <OWNER>/<REPO> --comments`
  > 3b. Bot inline comments, which can land after CI goes green or sit in a resolved thread (e.g. `unblocked[bot]`): `gh api repos/<OWNER>/<REPO>/pulls/<PR>/comments --paginate --jq '.[] | {id, in_reply_to_id, path, line, body, user: .user.login, type: .user.type}'`. Include each top-level `Bot` comment that no reply from `gh api user --jq .login` answers, unless step 1 already has it.
  > 4. **Include bot authors.** Skip `check-pr` summary reports, replies already posted by this workflow, the "Left over from the review" comment (already judged), and pure status noise (coverage tables, deploy previews).
  > 5. For each item read the referenced file at the flagged location.
  > 6. Return a structured list. Per item:
  >    - **id**: inline comment `databaseId` (for in-thread replies), or `review:<id>` / `general`
  >    - **source**: `thread` / `review` / `comment`
  >    - **file:line**: path + line, or `—`
  >    - **author**: login, `(bot)` if a bot
  >    - **review state**: `CHANGES_REQUESTED` / `COMMENTED` / `—`
  >    - **feedback**: the final intent in one line, plus the exact key quote
  >    - **context**: what the code currently does there
  >
  > Return only the list.

**Expediter items (factory run only):** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/factory/run.sh expo-take <KEY>` prints the `expo` agent's findings once (`[]` when none). Add each to the list: id `expo:<n>`, source `expo`, author `expo`, file:line from its `item`, feedback = `item` + `why`, suggested `fix` as context. They go through step 3 like any other item.

No items → report "no open feedback" and stop.

### 3. Verify accuracy (Opus subagent)

Spawn a subagent (`subagent_type: "general-purpose"`, `model: "opus"`, description `"Verify PR feedback accuracy"`). It must be skeptical — a confident reviewer is not evidence. Prompt with the step 2 list, `PR`, `OWNER/REPO`, and:

  > You are verifying PR review feedback before anyone acts on it. Assume each item may be wrong until the code proves otherwise.
  >
  > Context: `gh pr diff <PR> --repo <OWNER>/<REPO>`, the repo's `CLAUDE.md`, and the ticket (file, Jira, Linear, Sous or GitHub issue) if the branch name contains a key.
  >
  > For each item, reading the code at the current HEAD:
  > 1. Is the claim factually true — does the bug/issue actually exist here?
  > 2. Is it stale — already fixed, or pointing at lines that have since changed?
  > 3. Does following it conflict with `CLAUDE.md`, repo conventions, or the ticket's intent? Is it scope creep (grep to confirm a "do it properly" target is actually used)?
  > 4. A person's design request on a screen this PR changes is `valid`, even where it changes the look, labels or layout the PR shipped: it is part of the spec. It contradicts what an acceptance criterion says the feature does → `needs-human`; on looks alone, the request wins.
  > 5. Bug claims: when cheap, write a focused failing test that reproduces it and run it. Leave the test file in place and report its path. Do not change production code.
  >
  > Return per item:
  > - **id**, **file:line**, **author**
  > - **verdict**: `valid` / `partial` (say which part holds) / `invalid` / `needs-human` (product or architecture call)
  > - **evidence**: file:line references, test name + output if a repro was run
  > - **action**: the concrete change to make (`valid`/`partial` only)
  > - **repro test**: path, or `—`

### 4. GATE — verdict table

Present and stop:

```
# │ file:line │ author │ state │ verdict │ evidence │ action
```

`valid`/`partial` default to apply; `invalid`/`needs-human` default to skip. Every item from a bot author → print the table and apply the defaults without waiting. Any human-authored item → the user approves, flips items, or edits actions — once (AskUserQuestion: "Apply the defaults?" apply / edit / skip all).

Delete repro tests for unapproved items. Nothing approved → skip to step 6 (replies only, no push).

### 5. Implement

Invoke the **`implement`** skill in **review mode** with `DIR`, `<base>` and the approved items (id, file:line, action, repro test path). It returns after green local checks and a local commit, with the self-review patch-id refreshed to cover it.

### 6. Push and reply

`git -C <DIR> push` (only if step 5 committed).

Then reply — no gratitude, no performative agreement, one or two sentences of technical substance:
- **Thread items** (applied, `invalid`, `needs-human`): `gh api repos/${OWNER}/${REPO}/pulls/comments/${COMMENT_ID}/replies -F body=@- <<'EOF'` with the reply, then `EOF` — applied: what changed; invalid: the evidence; needs-human: the open question.
- **Review/general items**: one `gh pr comment ${PR} --repo ${OWNER}/${REPO} --body-file - <<'EOF'` … `EOF` covering them all. Quoted heredocs keep apostrophes, backticks and `$` in replies intact.

Do not resolve threads — the reviewer does that. `expo` items get no GitHub reply: they live only in the summary and the `sdlc` handoff.

**Request bot re-review** (only if step 5 pushed): for each bot author with at least one applied item, ask it to review the pushed fix, once per bot, after the replies:

| Bot | Trigger |
|---|---|
| `unblocked[bot]` | `gh pr comment ${PR} --repo ${OWNER}/${REPO} --body '@unblocked review'` |

Bots not in the table: skip (most re-run on push). Never request re-review from a bot whose items were all `invalid`/`needs-human`.

### 7. Summary

Return (and print):
- **applied**: id, file:line, change
- **skipped**: id, file:line, verdict, reason
- **checks**: local check result
- **pushed**: commit sha, or `no`
- **re-review requested**: bot logins, or `—`

## Unattended

Unattended = inside an [unattended run](../sdlc/autonomous.md#unattended-runs) past its gate. Step 4 prints the table and does not wait: apply `valid`/`partial`, skip `invalid`/`needs-human` (both still get replies in step 6). Step 1d's dirty-tree or wrong-branch stop stays a hard stop.