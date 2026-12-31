# sdlc-kit

**Enforced, not advised.** A ticket-to-reviewed-PR pipeline for Claude Code, Codex and Antigravity whose rules are code, not prose: hooks block unsafe git in unattended runs, a merge gate stops unreviewed merges, an asks ledger remembers what you said, every gated skill an unattended run drives has a fixed Unattended answer, and a fresh agent proves each change black-box before the PR opens.

It needs no tracker account (tickets are markdown files in your repo, or Jira, Linear, GitHub or Sous) and works on any stack: test, lint and build commands are pinned in `.sdlc/config.json` or discovered from `AGENTS.md`/`CLAUDE.md`, CI workflows, then manifests.

## Install in 30 seconds

Claude Code:

```text
/plugin marketplace add danielstclair/sdlc-kit
/plugin install sdlc-kit@sdlc-kit
```

Codex:

```sh
codex plugin marketplace add danielstclair/sdlc-kit
codex plugin add sdlc-kit@sdlc-kit
```

From a local clone instead: `codex plugin marketplace add /absolute/path/to/sdlc-kit`.

Antigravity (`agy`):

```sh
agy plugin install /absolute/path/to/sdlc-kit
```

Needs `gh` (authed), `jq` and `node`. Loose copies of these skills in `~/.claude/skills`, or the guard hooks in `~/.claude/settings.json`, make the hooks fire twice: remove them first. Codex and Antigravity details, other trackers and every prerequisite are in [docs/reference.md](docs/reference.md).

## First win: a cold repo, no tracker

In any git repo with a GitHub remote, with no config and no ticket account:

1. Write the ticket. Copy [`docs/example-ticket.md`](docs/example-ticket.md) (a small filled-in feature) or the bare [`template.md`](skills/create-ticket/template.md) to `ticket.md`, and replace its content with yours. The ticket check needs every one of these: Context and Goal, the repo in Pointers, acceptance criteria each with Given/When/Then and Verified by, a `T#` per criterion naming its test file, and a real test command. Or skip the file and describe the work in a sentence; `/sdlc` drafts the ticket and asks for what is missing.
2. Run `/sdlc-kit:sdlc @ticket.md`.
3. `sdlc` imports the file as `LOCAL-<n>` under `.sdlc/tickets`, checks it against the template. A ticket that passes goes straight to the build: typing the command is your approval. One that fails gets a checklist of what is missing, then one preview to approve. That preview is the only gate, and a plain description (no file) goes through it too.
4. It then branches a worktree, writes all the failing tests first, implements everything in one go, reviews its own diff against your acceptance criteria and fixes what it finds in one batch, proves the change black-box with [`prove-it`](skills/prove-it/SKILL.md), opens the PR, and fixes CI and review feedback without asking.

Merging stays yours: `/sdlc-kit:release` only runs when you ask for it, and the factory merges only when you tell it to release a run, or switch on `merge on`. Unreviewed merges into the default or a protected branch are refused; `/sdlc-kit:guards off review` stops that.

## Leave it running: the software factory

In Claude Code, a switch turns your backlog into PRs while you do something else:

```text
/sdlc-kit:sdlc on            # watch this repo; two tickets at a time
/sdlc-kit:sdlc triage on     # optional: also pick small, clear GitHub issues you wrote
/sdlc-kit:sdlc merge on      # optional: merge its own PRs once they pass, in every repo it watches
/sdlc-kit:sdlc decide on     # optional: settle its open choices with a consultant before asking you
/sdlc-kit:sdlc status        # what runs, what waits, what needs you
/sdlc-kit:sdlc off           # finish what is running, then stop
```

- **You choose the work.** It takes tickets you labelled `factory-ready`. With `triage on` it also picks from the GitHub issues you wrote and nobody else commented on, but only small, clear ones that stay away from auth, payments, data migrations, deleting data and CI workflows. Those it finds unclear, outdated, big or risky come back as questions in `status`: answer in the issue, or label it `factory-ready`.
- **Unclear tickets get a second look** through the history, docs and related tickets before you are asked. For a ticket you labelled, answer what is left with `/sdlc-kit:sdlc tell KEY "…"`.
- **Big GitHub tickets are split** into up to eight sub-issues of about 300 changed lines each, one PR per part, run in order. You are asked only when the parts would drop, add or change an acceptance criterion.
- **Dependent tickets wait.** A GitHub ticket blocked by an open issue starts once that issue is closed, and a ticket that changes the same files as an unmerged run waits for it.
- **Waiting costs no slot.** A run that needs your answer or another ticket gives its slot back and goes on later. After a usage limit it goes on by itself.
- **Nothing merges unchecked.** A PR merges only when it passes GitHub's checks or, where there are none, your repo's own test, lint and typecheck commands, run on this machine with the latest base branch merged in.
- **It stops itself** after three different tickets in a row need you.

To have it start with tickets that are worth running, `/sdlc-kit:sdlc pick` checks your open ones against the code and labels those you choose. [How the switch works](skills/sdlc/factory.md#the-switch).

## Demo

Demo: coming soon. Until then, see what the black-box proof step produces in [`prove-it`](skills/prove-it/SKILL.md).

## Which skill?

| You have | Run |
|---|---|
| a ticket, a description or an `@file`, and you want a PR | `/sdlc-kit:sdlc <KEY \| "description" \| @file>` |
| several tickets, maybe across repos | `/sdlc-kit:sdlc KEY KEY…` (factory mode) |
| a backlog to work through in the background | `/sdlc-kit:sdlc on` until `/sdlc-kit:sdlc off` ([the software factory](#leave-it-running-the-software-factory)); `/sdlc-kit:sdlc pick` to choose tickets for it |
| a task in plain words, and you don't want to pick the skill | `/sdlc-kit:sdlc chain <task>` |
| research, a spike, or work that needs no ticket or PR | `/sdlc-kit:sdlc <task>` hands it to `agent-team`, or call `/sdlc-kit:agent-team` directly |
| a ticket to write up for someone else | `/sdlc-kit:create-ticket` |
| a ticket you want summarized in this session (read-only; `implement` passes `--start` to move it to In Progress) | `/sdlc-kit:fetch-ticket` |
| a ticket you want to code yourself, step by step | `/sdlc-kit:implement` then `/sdlc-kit:deliver` |
| a PR with red CI | `/sdlc-kit:check-pr` |
| a PR with review comments | `/sdlc-kit:pr-feedback` |
| a diff to review | `/sdlc-kit:review` |
| a change to prove works, the way a user would use it | `/sdlc-kit:prove-it` |
| a design to critique and improve until it is great | `/sdlc-kit:design-loop <artifact \| file \| URL>` |
| PRs to review, fix until clean, and merge while you're away | `/sdlc-kit:release --until-clean <PR…>` |
| a green, approved PR | `/sdlc-kit:release` |
| no idea what to do next | `/sdlc-kit:daily-triage` |

`/sdlc` is the one front door: it routes a ticket, a description or an `@file` to a PR, several tickets to factory mode, `chain <task>` to a chain of skills (typed only), and only research, a spike, or work you say needs no ticket or no PR to `agent-team` (a plain feature description goes to create mode). The rest of the table is parts you can call directly. `stc-mode` and the `sdlc-factory` skill were earlier front doors; both are gone.

Every skill shows its arguments as a placeholder when you type its name. `implement`, `fetch-ticket`, `check-pr`, `pr-feedback` and `release` fall back to the current branch's ticket or PR when you leave the argument out.

## Recipes

Copy, fill the angle brackets, run from inside the target repo.

```text
/sdlc-kit:sdlc "Add <behavior> to <component>. Done when <observable result>. Not in scope: <thing>."
/sdlc-kit:sdlc "Bug: <action> gives <actual> instead of <expected>. Repro: <steps>."
/sdlc-kit:sdlc @ticket.md                      # a filled-in copy of skills/create-ticket/template.md, imported as LOCAL-<n>
/sdlc-kit:sdlc PROJ-123                        # existing ticket: checked against the template, then built
/sdlc-kit:sdlc MAX=2 PROJ-1 PROJ-2 OTHER-7@/abs/path/to/other-repo
/sdlc-kit:implement PROJ-123 --worktree        # your plan gate, in an isolated worktree
/sdlc-kit:review deep --focus performance      # current branch against its base
/sdlc-kit:sdlc chain "Address the review on PR 42, then get CI green."
/sdlc-kit:agent-team --away "Find why <symptom> happens in <area> and propose a fix with a failing test."
```

A good description names the behavior, how you'd see it's done, and what's out of scope. `create-ticket` asks for whatever is missing before anything is built.

## Skills

The front door (`sdlc` and its modes) first, then parts you can call directly:

| Skill | What it does |
|---|---|
| `sdlc [KEY \| @file \| "description"]` | create/check ticket → implement in worktree → PR → CI + review fixes → ticket In Review; say pause to stop with a handoff note, and `/sdlc KEY` again resumes at the next stage |
| `sdlc [--away] [MAX=n] KEY KEY[@path]…` / `status` / `retry` / `cancel` / `clear` / `resume` / `away off` / `tell KEY "…"` (factory mode) | one machine-wide queue of `ready-for-agent` tickets across repos, `sdlc` as N background cooks in your session, an expediter check per PR, live stage dashboard (ready and cancelled runs move to History after a day); `--away` runs it without waiting on you, `tell` answers or redirects a run from any session; a lone Jira epic key asks whether to run its open children this way. Typed only: the model never starts it on its own |
| `sdlc on [MAX=n] [paths]` / `off` / `off now` / `merge on\|off` / `decide on\|off` (the software factory) | a switch, per machine, for any repo and tracker, [GitHub Projects boards](docs/reference.md#github-projects) included: while on, a background session looks every 15 minutes for tickets you labelled `factory-ready` in the repos you turned it on in, runs two at a time to ready PRs, and drains itself after three in a row need you. It looks deeper into unclear tickets; on GitHub it also splits big ones and runs dependent ones in order. `tell KEY\|chef "…"` reaches it from any session in seconds, "release it" included. `off` finishes what is running and leaves nothing armed, and prints a summary. It merges only with `merge on` or when you tell it to; `triage on` lets it pick small, clear GitHub issues itself. Claude Code only ([details](skills/sdlc/factory.md#the-switch)) |
| `sdlc pick [n\|KEY…\|follow-ups]` | fills the factory's queue: a read-only scoper (Opus) checks up to 5 open tickets against the base branch, sorts them into good to run, stale and needs detail, and writes the brief the cook works from; the ones you choose get `factory-ready`; `follow-ups` turns old bundled review follow-up issues into one small ticket per item worth doing ([details](skills/sdlc/pick.md)) |
| `create-ticket`, `fetch-ticket` | write / read agent-ready local file, Jira, Linear, GitHub issue or Sous tickets (file keys are `LOCAL-<n>`, GitHub keys are `GH-<n>`); readiness pre-checks (already built? rejected before? bug reproduces?) label each `ready-for-agent` or `ready-for-human`. The description follows [`template.md`](skills/create-ticket/template.md) |
| `implement [KEY] [--worktree] [--no-prove]` | a ticket to a local commit in [two passes](skills/implement/passes.md), optionally in a fresh worktree with deps and env files set up. Make it work: all tests first, at seams agreed in the plan, then all the code. Make it good: an evidence-backed Correctness, Spec and Standards self-review pinned to the diff's patch-id, plus a check against the mockups for UI, one batch of fixes, the full suite, then a black-box `prove-it` run |
| `deliver`, `check-pr`, `pr-feedback` | local checks → PR (with a Proof section from `prove-it`) → CI watchdog (any GitHub repo, stack, or CI provider; CI fixes climb Sonnet → Sonnet → Opus, skipping tiers for failure signatures already seen) → review-comment fixes |
| `sdlc chain <task>` (chain mode) | Skip The Chatter: one task in plain words. Hands off to `sdlc`, `agent-team` or `create-ticket` when one fits whole; otherwise chains skills, forks leaf skills to the cheapest capable model ([`routing.md`](skills/sdlc/chain/routing.md)), asks once, then runs unattended under the guard. Each step's tokens are measured from the session transcript into `~/.claude/sdlc-kit/stc-mode-runs.jsonl`: `skills/sdlc/chain/run.sh report` totals runs, `run.sh usage <transcript.jsonl>` totals any session (e.g. an `/sdlc` run) to compare. Typed only. `/stc-mode <task>` is a deprecated alias for one release |
| `agent-team [--away] <task>` | research, a spike, or work that needs no ticket or PR (`sdlc` hands it these; call it directly too): you're the chef; implementer, tester, verifier, prover, consultant and scout cook; check-ins at findings/plan/scope/done, or unattended in away mode, whose guard (no push, PR or merge) covers only the session that started it |
| `daily-triage` | what to work on now: at most 3 picks from review requests, your PRs, assigned issues, factory-mode runs, Sous tasks and an optional planning dir; read-only and unattended, ending in a `DAILY-TRIAGE:` JSON line the Sous app parses |
| `pre-review` | headless first pass over a pull request for Sous: reads it through Sous MCP only (no local reads, since it runs unattended on others' code), drafts line comments, and writes a review brief (summary, risk, Focus / Skim / Skip per file), ending in a `PRE-REVIEW:` JSON line; never submits; suggests `review deep` on high risk. The Sous app bundles an identical copy, kept in sync by Sous's `tools/sync-pre-review.sh` and CI |
| `review [quick\|standard\|deep] [target] [--focus X]… [--comment] [--fix]` | code review in three levels: quick (correctness), standard (+ standards and spec, verified), deep (+ security, blast radius, up to 2 auto lenses); `--focus` adds a lens (`accessibility`, `performance`, `design`, or free text) at any level; axes reported separately; `--comment` drafts a pending GitHub review (Sous can't submit its own drafts on that PR until you submit or discard it), `--fix` hands findings to `implement`; `deliver` runs `standard` before opening a PR, unless `implement` already reviewed the same diff, and records it on the PR for `release`; ends in a `REVIEW:` JSON line |
| `release [PR…] [--ready] [--no-review]` | one or many PRs: precheck (commits not reviewed yet are reviewed then; only high findings block, medium and low never do: the ones worth doing become small tickets) → one confirmation, or none when your request named the PRs → merge (queue or squash) in stack order → cut the version from the changelog fragments (`changes/*.md`) → watch post-merge CI/CD → watch the app in Grafana → ticket (file, Jira, Linear, GitHub issue or Sous) to its done status; per-repo settings in the target repo's `.claude/release.json`. Runs only when you ask for a release or merge; the model never merges on its own initiative |
| `release --until-clean [PR…]` | reviews and fixes each PR until a round finds nothing medium or higher, runs the repo's own checks on the exact commit, then merges them in stack order through the rest of `release`. Leaves a PR out when a problem survives two fixes or after five rounds; low findings are listed and never hold a merge. Runs only when you ask for it, and asks nothing after that |
| `prove-it [KEY \| "ACs"] [--base ref] [--allow-qa-deploy] [--post]` | black-box proof that a change works as used: a fresh `prover` finds how the repo verifies changes (its verification skill, then its docs, scripts, CI and recent PR test plans, then [`strategies.md`](skills/prove-it/strategies.md)) and drives it: Playwright spec with video for UI, dry runs for workflows, a local server or an authorized QA deploy for APIs. Evidence lands in `~/.claude/sdlc-kit/proofs/<KEY>/`; ends in a `PROVE-IT:` JSON line. `implement` runs it as step 9.6 (`--no-prove` skips), `deliver` puts a Proof section in the PR, agent-team runs it at its `prove` station. Visual changes are screenshotted on base and branch with a pixel diff; `--post` (and `deliver`'s Proof section) pushes the screenshots, GIFs and videos to a `proof-assets/<KEY>` branch and embeds them in the PR side by side. QA deploys need the repo's explicit permission or yours; production never |
| `taste-test [map\|audit\|deep\|ux\|regression\|full\|verify\|fix] [scope]` | audit a feature or a whole app the way a user meets it: maps every journey and branch, checks function, UX and accessibility, keeps the graph, findings and coverage in the project's `.audits/`, compares runs to catch regressions, and writes a self-contained `report.html` with an ordered action plan; read-only unless you ask for `fix` |
| `design-loop <artifact \| file \| URL> ["reaction"] [--min 9] [--rounds 3]` | improve a design until every axis is 9 or above: takes your likes and dislikes from what you or the agent that made it already said, asks once for the rest with options drawn from the design, then runs without you and posts progress. A fresh `design-critic` uses the rendered page and grades it: accessibility, exits and, when it belongs to something that exists, Fit (does it match your design system or sibling screens?) are pass/fail; clarity, speed, craft, delight and your brief are judged openly. Taste changes must win a blind comparison, and a second critic confirms the result. A shared artifact is published only when you say so; ends in a `DESIGN-LOOP:` JSON line |
| `guards [on\|off <guard…\|all>] [relaxed\|strict] [reset]` | show the guards or switch them, one by one or all at once; `relaxed` (default) or `strict` sets what away factory runs may do; by default only `asks` and `review` touch an attended session |
| `commit-messages` | the commit format the above use (planning, TDD and the PR body use the [skills map](docs/reference.md#skills-map): your skill, a default plugin skill when installed, else the kit's builtin) |

## More

- [User guide](https://danielstclair.github.io/sdlc-kit/guide/): install, open your first PR, use individual skills, and operate the factory and its guards.

- [docs/reference.md](docs/reference.md): agents, hooks and guards, Codex, prerequisites, trackers, skills map, every env var and config key, tests and eval coverage.
- [docs/comparison.md](docs/comparison.md): how sdlc-kit differs from other skill kits, and when not to use it.
- [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).
- Tour of the pipeline, skills and guardrails: [danielstclair.github.io/sdlc-kit](https://danielstclair.github.io/sdlc-kit/)
- [MIT licensed](LICENSE).
