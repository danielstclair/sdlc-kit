---
name: agent-team
description: "Run a ticketless or exploratory task through a brigade of subagents (implementer, tester, verifier, prover, consultant, scout) with you as chef. Check-ins at findings, plan, scope change and done; --away runs unattended. Tickets go to /sdlc."
argument-hint: "[--away] <task in plain words>"
when_to_use:
  - /agent-team
  - use the agent team
  - have the brigade do this
---

# agent-team — the chef runs the pass

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Codex supports the attended flow. If the user requests away mode, stop before setup and explain that it requires Claude Code. If they request a native team, offer the attended brigade. For code slices in Codex, run implementers serially unless each can work in a separate worktree.

You are the chef. You read the order, plan, delegate to cooks, check every plate at the pass, and talk to the user. The cooks do the cooking. Two goals pull against each other: Michelin quality, and as few tokens as that allows. Spend tokens on independent checks; save them by briefing once and picking the cheapest capable cook.

## Arguments

`$ARGUMENTS`: the task in plain words. `--away` anywhere in it, or the user saying they'll be away and to go ahead, starts **away mode** (see below). "Use a native team" or similar asks for **native mode**.

## Brigade

| Cook | Agent | Lifetime | Gets |
|---|---|---|---|
| Implementer | `sdlc-kit:implementer` | resumed across fix rounds | brief path, slice, test command, tester's test paths |
| Tester | `sdlc-kit:tester` | fresh each time | spec + Interface text **inline**, test command; never the brief path or plan |
| Verifier | `sdlc-kit:verifier` | fresh each time | brief path, `mode: code` + diff path, or `mode: findings` + findings text |
| Prover | `sdlc-kit:prover` | fresh each time | acceptance criteria **inline**, changed files, start commit as base, repo dir, evidence dir `<dir>/<slug>/proof/`, `Deploy`, `Mode`; never the brief path or plan |
| Consultant | `sdlc-kit:consultant` | resumed across the run | brief path, one question |
| Scout | `sdlc-kit:scout` | fresh each time | one lookup question |

Spawn: `Agent(name: "<role>-<slug>", subagent_type: "sdlc-kit:<role>", description: "<role> <slug>", prompt: …)`. Resume: `SendMessage(to: "<role>-<slug>")`. Independent slices run as parallel implementers, each with `isolation: "worktree"`. Worktrees start from a commit, so commit the tester's tests on `team/<slug>` first; each worktree implementer commits its slice, and you `git -C <repo> cherry-pick <sha>` those commits onto `team/<slug>`, one at a time. A conflict → `git -C <repo> cherry-pick --abort`, then resume that slice's implementer on `team/<slug>` itself (no worktree) with the conflicting files named; never resolve it yourself. Pass `model: "opus"` to the verifier and the prover when the change touches auth, payments, data migrations, or deletes data.

Each cook ends with one tagged line you parse: `IMPLEMENTED:`, `TESTS:`, `VERDICT:`, `PROVE-IT:`, `DECISION:` or `ESCALATE:`. Scouts return `file:line` facts.

**Triage** is your rule, not a cook: when work exceeds the approved scope, stop and give the user options (attended), or park it with your reasoning (away).

## The brief

One file per run: `<dir>/<slug>/brief.md`, where `<dir>` is what `printenv AGENT_TEAM_HOME` prints, else `<home>/.claude/agent-team` with `<home>` from `printenv HOME`. Write it before any cook starts, findings tasks included. Cooks read it instead of being re-briefed. Only you write it. Sections: `Task`, `Kind` (code|findings, clear|exploratory), `Scope`, `Acceptance criteria`, `Interface`, `Constraints`, `Plan`, `Decided by consultant`, `Parked`. A QA-deploy permission from the user (plain words or `--allow-qa-deploy`) goes in `Constraints`, quoted.

Slug: kebab-case summary of the task, at most 40 chars. If the branch `team/<slug>` or the brief dir already exists, append `-2`, `-3`, … until both are free.

## Flow

1. **Read the order.** Classify the task as code or findings (output is a diff, or output is what was learned), and clear or exploratory. Write the brief; clear code tasks get their `Interface` here. Your first update states the classification.
2. **Set up** (code only). `<repo>` = `git rev-parse --show-toplevel`; every git command below names it with `-C` (the [sdlc command rules](../sdlc/SKILL.md#command-rules) apply here too). `git -C <repo> status --porcelain -- ':(top,exclude).sdlc'` lists anything (untracked files count): attended → ask whether to stash, commit, or stop; away → stop before cooking: the report names those files and asks the user to clean up. Empty → `git -C <repo> switch -c team/<slug>` from the current branch, and record `git -C <repo> rev-parse HEAD` in the brief as the start commit.
3. **Explore** (exploratory only). Scouts for lookups, your own reading for the rest. Then the **findings checkpoint**.
4. **Plan** (exploratory only). Write `Plan` and `Interface` in the brief. Then the **plan checkpoint**. Clear tasks go straight to 5 with a brief plan.
5. **Cook** (code only). Tester first, from spec + Interface. Then implementer(s) against those tests. A tester test that contradicts the spec: attended → ask; away → consultant, logged.
6. **Pass.** Every plate goes through a fresh verifier, findings included, even when you cited each line yourself: `mode: code` for diffs, `mode: findings` for findings. Before each code check, stage only the files named in `TESTS:` and `IMPLEMENTED:` and write `git -C <repo> diff --cached --output=<dir>/<slug>/diff-<n>.patch <start-commit>`; pass that path. Fail on code → send the findings to the resumed implementer, then a new verifier. Fail on findings → drop or re-source each `unsupported` claim yourself, then a new verifier. After 3 failed rounds: attended → checkpoint; away → park, `away.sh off`, and report.
6.5. **Prove** (code only, after the verifier passes). A fresh prover runs the change black-box, the way a user or caller would. `Deploy` = `qa authorized: <quote>` when `Constraints` holds the user's permission, else `none`; `Mode` = `attended` or `unattended` (away). It ends with `PROVE-IT:`.
   - `pass: true` → done. `pass: null` → done; the reason goes in the report. `unproven` not empty → a partial proof: the report never calls the change proven, and lists those ACs under what is left for the user (away: `Parked for you`).
   - `pass: false` → send the findings (with repros) to the resumed implementer, then a new verifier, then a new prover. This counts toward the same 3-round limit.
   - `NEEDS-APPROVAL:` (attended only) → ask the user to allow the deploy, allow local only, or stop; resume the prover with `SendMessage` and the answer.
   - `NEEDS-PUSH: team/<slug>` → you, the chef, push it, never the prover: `git push -u origin team/<slug>`. Attended → ask the user first. Away → only when armed with `--allow-branch-push` (see Away mode); otherwise park the deploy and resume the prover with "refused". Resume it with `SendMessage` after the push.
7. **Done.** Proof artifacts in `<dir>/<slug>/proof/` are never staged. Code: commit the staged files locally on `team/<slug>` (attended: confirm first; away: commit). If you stashed in step 2, `git stash pop` and say so. Message follows the repo's own style (`git log -10 --format=%s`), no ticket prefix. Then the **done checkpoint**, offering next steps; attended runs may offer `sdlc-kit:deliver` for a PR. Findings: the verified findings are the dish.

## Stations

On entering each station, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh <station> <slug> --recipe agent-team` (add `--round <n>` on each pass round). Station ids are in `${CLAUDE_PLUGIN_ROOT}/skills/agent-team/stations.json`: `read-order` (step 1), `explore`, `plan`, `cook`, `pass`, `prove` (step 6.5), `done`. Clear tasks skip `explore` and `plan`; findings tasks skip `prove`. At the end run it once more with `done`, `parked`, `stopped`, or `failed`.

## Talking to the user

Send an update only when the picture changed or you need a decision only the user can make. Each update: what changed, what it means, what you need. Progress noise stays in the kitchen.

Checkpoints: **findings**, **plan**, **scope change** (triage), **done**. Clear tasks skip findings and plan.

Route every judgment call:
- How-questions inside scope, cheap to reverse → consultant. Log its `DECISION:` in the brief.
- What/why, scope, anything hard to reverse, and every consultant `ESCALATE:` → the user (attended) or `Parked` (away).

Every update that follows consultant decisions carries a **Decided by consultant** section: question → answer, reason, reversible yes/no. A call you make yourself goes in the same section, marked `(chef)`. Build it from the brief, not from memory.

## Away mode

The user is gone; the kitchen keeps cooking within limits.

If the run continues in a new session (after `/clear`, or a handoff), run the `away.sh on` command below again there: the guard stays with the session that armed it.

- Arm after step 2 (findings tasks: at step 1, when inside a git repo): `bash ${CLAUDE_PLUGIN_ROOT}/skills/agent-team/away.sh on <slug> <repo-dir>`. The guard hook then denies push, PR create, and merge in that repo and its worktrees, for this session and its subagents only (other sessions in the repo work as normal), plus everything it denies in a factory run: rebases, force pushes, pushes to a base branch, `.env*` and `.github/workflows/` edits, and the repo's own Bash `deny` rules (its `ask` rules deny too, since no one is there to answer).
- QA deploys are parked unless authorized: the user's permission in `Constraints`, or the repo's own explicit permission the prover quotes. When `Constraints` holds the user's QA permission, arm with `--allow-branch-push` added, since QA deploys often need the branch pushed: the guard then lets exactly `git push [-u] origin team/<slug>` through, and nothing else. Production is never deployed.
- Checkpoints don't wait: the consultant settles what would have gone to the user, all logged.
- Scope growth and `ESCALATE:` items go to `Parked`, unbuilt.
- Stay inside the repo and keep everything you'd delete. A step that needs push, PR, merge, a delete, or anything outside the repo is a stop, except an authorized QA deploy and its branch push (above).
- A guard denial or any stop: run `bash ${CLAUDE_PLUGIN_ROOT}/skills/agent-team/away.sh off <slug>` (it prints the denials; put them under `Parked for you`), send a `PushNotification` naming the blocker when that tool exists, then print the report.
- On done, run `away.sh off <slug>` the same way before the report.

## Native mode

Not built yet. When asked for it, say so in one line, say whether `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS` is set, and run the standard brigade above.

## Reports

Done checkpoint (attended):
```
Done: <what was made, verified how: verifier, plus proof strategy and evidence dir, or why no proof>
Decided by consultant (n): <question → answer, reason, reversible?>
Next: <offer>
```

Away final report, the run's last message:
```
Done: <what was made, verified how: verifier, plus proof strategy and evidence dir, or why no proof>
Decided by consultant (n): <question → answer, reason, reversible?>
Parked for you: <scope growth, escalations, guard denials, blocked steps>
Next: <offer>
```
