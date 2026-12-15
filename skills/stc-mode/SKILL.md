---
name: stc-mode
description: "Skip The Chatter: give one task in plain words and stc-mode picks the sdlc-kit skills that do it, chains them, routes each to the cheapest capable model, and runs the chain unattended after a single gate. Hands off to sdlc or agent-team when they fit whole. Typed only."
argument-hint: "<task in plain words>"
disable-model-invocation: true
---

# stc-mode — Skip The Chatter

On Codex, follow the [Codex runtime notes](../codex.md) for tool calls and skill paths.

`RUN=${CLAUDE_PLUGIN_ROOT}/skills/stc-mode/run.sh`. `STAGE=${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh`.

**Arguments:** `$ARGUMENTS`, the task in plain words. It may name tickets, PRs, repos or skills.

The [`sdlc` Command rules](../sdlc/SKILL.md#command-rules) apply: one command per Bash call, no `cd`, message bodies on stdin, never rebase or force-push, and a denied call is a hard stop.

## 1. Route

Read [`routing.md`](routing.md). Only skills listed there are callable, plus a skill from another plugin that the task names explicitly.

Decide in this order, and stop at the first match:
1. **One ticket, ticket to PR.** Hand off: run `sdlc` with the key. Log it with `bash $RUN log <slug> 1 sdlc handoff session handoff` and stop.
2. **Several tickets, each ticket to PR.** Hand off to factory mode: it goes through the gate below as one `sdlc` step with every key, and `sdlc`'s Dispatch accepts it because the user typed `/stc-mode`.
3. **Exploratory or ticketless work that needs a tester and verifier** (a new feature with no ticket, a research question). Hand off: run `agent-team` with the task, adding `--away` when the user said they'll be away. Log it and stop.
4. **Anything else.** Build a chain: an ordered list of steps, each one a row of `routing.md` with its arguments. Prefer the shortest chain that ends in what the task asks for. Examples:
   - "address the review on PR 42 then make sure CI is green" → `pr-feedback 42`, `check-pr 42`.
   - "review my branch deeply and fix what you find" → `review deep --fix`.
   - "what should I pick up, then start it" → `daily-triage`, then step 1 or 4 again on the pick (a replan).

A `never` row is never a step. When the task needs one, end the chain before it and print the command to type (`/release <PR>`).

Slug: kebab-case summary of the task, at most 40 chars.

## 2. Gate (the only question)

Write the plan to `<dir>/plan.md`, where `<dir>` is what `bash $RUN dir <slug>` prints: the task, the scope, and the steps table below. Then ask once with AskUserQuestion. Show:

```
stc-mode: <slug>
Scope: <repo>, branch <branch>, <what the run may change>

# │ skill │ args │ mode │ model │ why
...

Session model: <model>. <warning, if any>
```

Warnings:
- The session is on opus and no escalation trigger applies: `Inline steps run on opus. Restart on sonnet to save tokens.`
- An escalation trigger applies and the session is not on opus: `<trigger>: inline steps run on <model>, below the opus this change calls for.`

Options: run / change the plan / cancel. A change gets a new plan and the gate again. Cancel stops with `bash $STAGE stopped <slug> --recipe stc-mode`.

The "run" answer approves the whole chain and any replan within scope.

## 3. Arm

1. `bash $RUN on <slug> <repo>`. This arms the sdlc guard for the repo and its worktrees. While armed, merges, rebases, force pushes, pushes to a base branch, `.env*` edits and CI workflow edits are denied.
2. When a step will commit and the repo is on its base branch, `implement --worktree` creates the branch. Otherwise work on the current branch.
3. `bash $STAGE running <slug> --recipe stc-mode`.

## 4. Run each step

Before each step, Read `<dir>/plan.md`. It holds the plan and the step log, so the run survives context compaction. After each step, append a line `- step <n> <skill>: <outcome>, <outputs>` to it.

Tell every step it runs inside an unattended `stc-mode` run past its gate. Each sibling skill then applies its `## Unattended` section and asks nothing.

The `sdlc` limits apply to the siblings: `MAX_FIX_ATTEMPTS` = 2 and `MAX_REVIEW_ROUNDS` = 3. When a sibling's Unattended section runs `stage.sh <stage> <KEY>`, use the ticket key if the run has one and skip the call otherwise. stc-mode records its own stage under `<slug>`.

- **fork**: `Agent(subagent_type: "general-purpose", model: <model>, effort: <effort>, description: "stc-mode <skill>", prompt: …)` with this prompt: "Load `sdlc-kit:<skill>` with the Skill tool and run it with `<args>`. You are inside an unattended stc-mode run past its gate: ask nothing. End with one line `STEP: <json of the outputs routing.md lists>`." Read the token count from the Agent result.
- **inline**: invoke the skill with the Skill tool and its arguments. Tokens are not measured: leave them empty.
- **handoff**: invoke that skill and let it run to the end. It is the last step.

Log every step: `bash $RUN log <slug> <n> <skill> <mode> <model> <outcome> [tokens]`, where outcome is `ok`, `retried`, `failed` or `replanned`.

**Failure.** A fork that fails or returns no `STEP:` line gets one retry one tier up (`routing.md`, Escalation). An inline step that fails, or a retry that fails, is a hard stop.

**Replan.** When a step's output changes what the task needs, change the remaining steps without asking, as long as the change stays inside the approved scope. Examples: review finds a security issue, so add `review deep`; check-pr hands back review items, so add `pr-feedback`. Record each change in `plan.md` and log it as `replanned`. Anything outside the scope ends the run instead: a new repo, ticket or PR, a merge or release, or deleting data. The report gives the plan for it and the command to start it.

## 5. Finish

On completion, or a hard stop:
1. `bash $RUN off <slug>`. Each line it prints is a guard denial and goes under `Needs you`.
2. `bash $STAGE done <slug> --recipe stc-mode` (on a hard stop, `failed`).
3. Report, then send a `PushNotification` when that tool exists:

```
stc-mode: <slug> — <done | stopped: blocker>
# │ skill │ mode │ model │ outcome
...
Result: <PR URL, commit, findings, or what was learned>

Needs you:
- <blocker with its fix>
- <guard denials, verbatim>
- <the command for any out-of-scope next step, e.g. /release <PR>>
```

Omit `Needs you` when it is empty.
