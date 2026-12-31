# chain — Skip The Chatter

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

`RUN=${CLAUDE_PLUGIN_ROOT}/skills/sdlc/chain/run.sh`. `STAGE=${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh`.

**Arguments:** the task in plain words, what follows `/sdlc chain`. It may name tickets, PRs, repos or skills.

The [`sdlc` Command rules](SKILL.md#command-rules) apply: one command per Bash call, no `cd`, message bodies on stdin, never rebase or force-push, and a denied call is a hard stop.

Slug: kebab-case summary of the task, at most 40 chars.

## 1. Route

Read [`routing.md`](chain/routing.md). Only its rows are callable, plus a skill from another plugin that the task names explicitly. Decide in this order and stop at the first match. A list of bugs with no ticket is always a chain, never a handoff.

**Handoffs** run before any gate of chain's own, because each target has its own gate. Log the handoff with `bash $RUN log <slug> 1 <skill> handoff session handoff`, invoke the skill with the Skill tool, and let it run to the end. chain ends there: no Arm, no Finish. The [fix bar](#fix-bar) goes along: tell `sdlc` (1) that the run came from chain; in factory mode (2), run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/factory/run.sh fix-bar chain <KEY>…` with every key right after its enqueue step, so each cook finds it, in a later session too.
1. One ticket, or a description of one feature, to a PR → `sdlc` with the key or description (its single-ticket run, [`SKILL.md`](SKILL.md)).
2. Two or more tickets to PRs → `sdlc` with every key: Read [`factory.md`](factory.md) with them as items. Factory's gate phase approves each ticket.
3. Exploratory or ticketless work that needs a tester and a verifier (a new feature with no ticket, a research question) → `agent-team` with the task, plus `--away` when the user said they'll be away.
4. Only writing or updating a ticket → `create-ticket`.

**A chain** covers everything else: an ordered list of `fork` and `inline` rows with their arguments. Prefer the shortest chain that ends in what the task asks for. Examples:
- "address the review on PR 42, then make sure CI is green" → `pr-feedback 42`, `check-pr 42`.
- "review my branch deeply and fix what you find" → `review deep --fix`.
- "fix these UI bugs: …" with no ticket → `implement` in review mode with the whole list, never one run per bug; then `deliver` when the task asks for a PR.
- "audit checkout and fix what you find" → `taste-test audit checkout`, then `implement` in review mode with its findings.
- "what should I pick up next?" → `daily-triage`; the report ends with the command that starts the pick.

A `never` row is never a step. When the task needs one, end the chain before it, and the report gives the command to type (`/release <PR>`).

## 2. Gate

Write the plan to `<dir>/plan.md`, where `<dir>` is what `bash $RUN dir <slug>` prints. It holds the task, the scope and the steps table below. Then ask once with AskUserQuestion. Show:

```
chain: <slug>
Scope: <repo>, branch <branch>, <what the run may change>

# │ skill │ args │ mode │ model │ why
...

Session model: <model>. <warning, if any>
```

Warnings:
- The session is on opus and no escalation trigger applies ([`chain/routing.md`](chain/routing.md), Escalation): `Inline steps run on opus. Restart on sonnet to save tokens.`
- An escalation trigger applies and the session is not on opus: `<trigger>: inline steps run on <model>, below the opus this change calls for.`

Options: run, change the plan, or cancel. A change gets a new plan and the gate again. Cancel stops with `bash $STAGE stopped <slug> --recipe stc-mode`.

"Run" approves the whole chain and any replan inside the scope.

## 3. Arm

1. `bash $RUN on <slug> <repo>`. This arms the sdlc guard for the repo and its worktrees. While armed, merges, rebases, force pushes, pushes to a base branch, `.env*` edits and CI workflow edits are denied, unless the user switched that [guard](../guards/SKILL.md) off. It also starts the token window for step 4's log.
2. When a step will commit and the repo is on its base branch, `implement --worktree` creates the branch. For a bug list with no ticket, `git -C <repo> switch -c <slug>` creates it. Otherwise work on the current branch.
3. `bash $STAGE running <slug> --recipe stc-mode`.

## 4. Run each step

Before each step, Read `<dir>/plan.md`. It holds the plan and the step log, so the run survives context compaction. After each step, append a line `- step <n> <skill>: <outcome>, <outputs>` to it.

Tell every step that it runs inside an [unattended run](autonomous.md#unattended-runs) past its gate. Each sibling then applies its `## Unattended` section and asks nothing. That page also says what to do with a sibling's `<KEY>` calls when the chain has no ticket. The `sdlc` limits bound the siblings' retries: `MAX_FIX_ATTEMPTS` = 2 and `MAX_REVIEW_ROUNDS` = 3.

- **fork**: `Agent(subagent_type: "general-purpose", model: <model>, effort: <effort>, description: "chain <skill>", prompt: …)` with this prompt: "Load `sdlc-kit:<skill>` with the Skill tool and run it with `<args>`. You are inside an unattended chain run past its gate: ask nothing. End with one line `STEP: <json of the outputs routing.md lists>`."
- **inline**: invoke the skill with the Skill tool and its arguments.

After each step, log it: `bash $RUN log <slug> <n> <skill> <mode> <model> <outcome>`, where outcome is `ok`, `retried`, `failed` or `replanned`. The script measures the step's tokens from this session's transcript, subagents included.

### Fix bar

Work goes the way of [`passes.md`](../implement/passes.md): make it work, then make it good. Steps that find problems run before the step that fixes them, and one fix step takes all their findings as one batch.

A chain run, and an `sdlc` run or cook that chain handed its work to, fixes more than the siblings do by default. Of the findings that survive verification, inside the approved scope:
- **High and medium:** always fixed, whatever the confidence.
- **Low:** fixed when it affects the code or the documentation, meaning the fix changes a file in the repo (code, tests, config, docs, comments). Any other low finding, such as a remark, a question or an idea for later, is only reported.

This replaces the defaults of `review --fix`, `deliver` step 4b (there it runs before anything becomes a follow-up ticket) and `implement`'s leftovers, where only a cosmetic mockup mismatch may stay open. Still open after `MAX_FIX_ATTEMPTS`: high or medium → hard stop; low → report it under `Needs you` and go on.

**Failure.** A fork that fails or returns no `STEP:` line gets one retry one tier up ([`chain/routing.md`](chain/routing.md), Escalation). An inline step that fails, or a retry that fails, is a hard stop.

**Replan.** When a step's output changes what the task needs, change the remaining steps without asking, as long as the change stays inside the approved scope. Examples: review finds a security issue, so add `review deep`; check-pr hands back review items, so add `pr-feedback`. Record each change in `plan.md` and log the step that caused it as `replanned`.

**Scope change.** A new repo, ticket or PR, a merge or release, or deleting data is outside the scope. Rewrite the plan, update `plan.md`, and go through the gate (step 2) again with the new plan. The guard stays armed while you wait. If the user cancels, finish with what is done.

## 5. Finish

On completion, cancellation or a hard stop:
1. `bash $RUN off <slug>`. Each line it prints is a guard denial and goes under `Needs you`.
2. `bash $STAGE done <slug> --recipe stc-mode` (on a hard stop, `failed`; on a cancel, `stopped`).
3. Report, then send a `PushNotification` when that tool exists:

```
chain: <slug> — <done | stopped: blocker>
# │ skill │ mode │ model │ outcome
...
Tokens: <the line `bash $RUN report <slug>` prints>
Result: <PR URL, commit, findings, or what was learned>

Needs you:
- <blocker with its fix>
- <guard denials, verbatim>
- <the command for a never step or a next task, e.g. /release <PR>>
```

Omit `Needs you` when it is empty.
