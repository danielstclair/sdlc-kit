# sdlc-kit and other skill kits

Three well-known kits solve neighboring problems differently. This page says where sdlc-kit overlaps with them and where it does not. Each description comes from the kit's own README and skills.

## In one line each

| Kit | Shape |
|---|---|
| [addyosmani/agent-skills](https://github.com/addyosmani/agent-skills) | 26 skills (25 lifecycle skills plus a meta-skill) covering define, plan, build, verify, review and ship, behind 10 slash commands. Each skill is a workflow with verification gates and an anti-rationalization table of the excuses agents use to skip steps. Installs into many agents. |
| [mattpocock/skills](https://github.com/mattpocock/skills) | Small, editable skills for "real engineering": grilling sessions, a shared glossary, TDD, diagnosis, design, review. Its README argues against kits that own the process. |
| pstack, by Lauren Tan (poteto): [upstream for Cursor](https://github.com/cursor/plugins/tree/main/pstack), [port for Claude Code, Codex and others](https://github.com/michael-denyer/pstack-claude) | About 70 skills: principles as leaf skills, workflow skills and playbooks, and a `poteto-mode` router that says which to invoke. Verification is a theme throughout. The `open-pstack` installer targets many harnesses. |
| sdlc-kit | One pipeline from ticket to reviewed PR, with its rules enforced by hooks, scripts and tests. Claude Code, Codex and Antigravity. |

## What each does best

**agent-skills** covers the widest span of the lifecycle and is a good fit when a team that uses different agents wants one shared engineering vocabulary. Its anti-rationalization tables name the shortcut ("I'll add tests later") and answer it in the skill itself. They are advice the agent reads; whether it follows them is up to the agent. It also ships Claude Code hooks and a Gemini CLI adapter, so it is not advice only.

**mattpocock/skills** is the best fit when you want to understand and own every line of what your agent is told. Skills are small, split into ones only you can invoke and ones the model reaches for, and composed by you. Its grilling and glossary approach attacks a failure sdlc-kit handles only lightly: the agent not knowing what you meant. Its README names process-owning kits (GSD, BMAD, Spec-Kit) as the thing it exists to avoid. sdlc-kit also owns a process, so that critique applies to it: you adopt the pipeline or you do not.

**pstack** puts each principle in a leaf skill (prove it works, fix root causes, test behavior, subtract before you add) and routes to the right one through `poteto-mode`. It is the closest to sdlc-kit in its emphasis on verifying against the real artifact, and it covers a lot sdlc-kit does not: architecture, type design, prose, formal verification. Its portability across harnesses is a real strength.

## Where sdlc-kit differs

sdlc-kit owns the whole run and enforces rather than advises.

- **Enforcement.** A `PreToolUse` hook blocks merges, rebases, force pushes, pushes to a base branch and edits to `.env*` and CI workflows during autonomous runs; by default an away factory run may still rebase its own branch and edit CI workflows, which `/guards strict` denies. A merge gate, once you switch it on, denies a merge with no review of the PR's current change. Each guard has its own switch. A skill can be told to behave; a hook does not depend on being told.
- **Asks ledger.** What you said, with its conditions, is written to a ledger, checked before a merge, push to a shared branch, release, publish or delete, and re-read after a resume or compaction.
- **One human gate.** `/sdlc` previews the ticket once when you give it a description or a ticket that fails the check (a ticket that passes starts straight away), then runs in a worktree through PR, CI fixes and review fixes. Every gated skill has an `## Unattended` section with the fixed answer to each gate, so an unattended run never stalls on a question.
- **Black-box proof.** A fresh `prover` agent, with no view of the implementer's reasoning, drives the change the way a user would and records evidence before the PR opens.
- **Tests for the kit itself.** Shell logic has test suites, routing and behavior have evals, and a link checker covers the docs.
- **Tickets as the unit of work.** A markdown file, Jira, Linear, GitHub or Sous ticket carries acceptance criteria through to the proof.

The cost is opinion, and a narrower reach: Claude Code, Codex and Antigravity only.

## Using them together

sdlc-kit does not require any other kit. Its planning, TDD, PR-body and review steps read a skills map in `.sdlc/config.json`, so you can plug in a skill you prefer and keep the enforcement around it. With mattpocock/skills installed:

```json
{ "skills": { "tdd": "mattpocock-skills:tdd", "pr": "mattpocock-skills:pr", "review": "builtin" } }
```

A named skill that is not installed falls back to the kit's builtin instructions. See [the skills map](reference.md#skills-map). The `tdd` and `pr` skills above are mattpocock's, and they already are the defaults when installed. A leaf skill from pstack or a grilling session before `/sdlc` fits the same way: the skill does its job, and sdlc-kit's hooks and merge gate still apply around it.

## When not to use sdlc-kit

- You want small composable skills you assemble yourself, and you would rather own the process than adopt one.
- You do not work from tickets and pull requests. The pipeline assumes a branch, a PR and a ticket, even if the ticket is a markdown file.
- You need a harness other than Claude Code, Codex or Antigravity. sdlc-kit's hooks and subagent roles use those three; agent-skills and pstack reach more harnesses.
- You want advice rather than enforcement. If a hook that blocks a push or a merge would get in your way, the kit will feel like friction.
- You only need one narrow behavior, such as a commit-message format or a review pass. Take the single skill (`commit-messages`, `review`) or a leaf skill from another kit instead of the whole pipeline.
