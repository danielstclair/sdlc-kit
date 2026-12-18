# sdlc-kit and other skill kits

Three well-known kits solve neighboring problems differently. This page says where sdlc-kit overlaps with them and where it does not. It describes each kit in general terms from its public description; check each source for current details.

## In one line each

| Kit | Shape |
|---|---|
| [addyosmani/agent-skills](https://github.com/addyosmani/agent-skills) | Broad lifecycle discipline: skills for each stage of engineering work, with anti-rationalization tables that pre-empt the excuses an agent gives for skipping a step. Built for many harnesses. |
| [mattpocock/skills](https://github.com/mattpocock/skills) | Small, composable skills you read, own and edit. It argues against kits that take over your process. |
| poteto's pstack | Principles as leaf skills plus a router, a strong focus on verifying work, and a generator that targets several harnesses. |
| sdlc-kit | One pipeline from ticket to reviewed PR, with its rules enforced by hooks, scripts and tests. Claude Code and Codex. |

## What each does best

**agent-skills** covers the widest span of the lifecycle and is the better starting point when you want a shared engineering vocabulary across a team that uses different agents. Its anti-rationalization tables are a good idea: they name the shortcut and answer it. They are advice the agent reads. Whether the agent follows them is up to the agent.

**mattpocock/skills** is the best fit when you want to understand every line of what your agent is told. Each skill is small enough to read in a minute and change. You compose the workflow yourself, so nothing runs that you did not choose.

**pstack** puts the principle in a leaf skill (prove it works, fix root causes, test behavior) and routes to it. Its emphasis on verification and on measuring before trusting a number is close to sdlc-kit's own.

## Where sdlc-kit differs

sdlc-kit owns the whole run, and enforces rather than advises.

- **Enforcement.** A `PreToolUse` hook blocks pushes, merges, rebases and edits to `.env*` and CI workflows during autonomous runs. A merge gate denies a merge with no review marker for the PR's current head. A skill can be told to behave; a hook does not depend on being told.
- **Asks ledger.** What you said, with its conditions, is written to a ledger, checked before a merge, push to a shared branch, release, publish or delete, and re-read after a resume or compaction.
- **One human gate.** `/sdlc` previews the ticket once, then runs in a worktree through PR, CI fixes and review fixes. Every gated skill has an `## Unattended` section with the fixed answer to each gate, so an unattended run never stalls on a question.
- **Black-box proof.** A fresh `prover` agent, with no view of the implementer's reasoning, drives the change the way a user would and records evidence before the PR opens.
- **Tests for the kit itself.** Shell logic has suites run on macOS and Linux in CI, routing and behavior have evals, and a link checker covers the docs.
- **Tickets as a first-class input.** A markdown file, Jira, Linear, GitHub or Sous ticket is the unit of work, with readiness checks and acceptance criteria carried through to the proof.

The cost is opinion: sdlc-kit has a process, and you adopt it.

## Using them together

sdlc-kit does not require any other kit. Its planning, TDD, PR-body and review steps read a skills map in `.claude/sdlc.json`, so you can plug in a skill you prefer and keep the enforcement around it:

```json
{ "skills": { "tdd": "mattpocock-skills:tdd", "pr": "mattpocock-skills:pr", "review": "builtin" } }
```

A named skill that is not installed falls back to the kit's builtin instructions. See [the skills map](reference.md#skills-map). The leaf skills from the other kits, such as a TDD loop, a diagnosis loop or a verification principle, can run inside an sdlc-kit run, and sdlc-kit's hooks and merge gate still apply around them.

## When not to use sdlc-kit

- You want small composable skills you assemble yourself, and you would rather own the process than adopt one.
- You do not work from tickets and pull requests. The pipeline assumes a branch, a PR and a ticket, even if the ticket is a markdown file.
- You need a harness other than Claude Code or Codex. sdlc-kit's hooks and subagent roles use those two; other harnesses are out of scope.
- You want advice rather than enforcement. If a hook that blocks a push or a merge would get in your way, the kit will feel like friction.
- You only need one narrow behavior, such as a commit-message format or a review pass. Take the single skill (`commit-messages`, `review`) or a leaf skill from another kit instead of the whole pipeline.
