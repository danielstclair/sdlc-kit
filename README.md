# sdlc-kit

Plugin for Claude Code and Codex that takes a feature from a local markdown ticket, Jira, Linear, GitHub issue or Sous ticket to reviewed PR. It needs no tracker account: with none configured it keeps tickets as markdown files in the repo. Works with any stack: test/lint/build commands are discovered from `AGENTS.md`/`CLAUDE.md`, CI workflows, then manifests (package.json + lockfile, Makefile, pyproject, Cargo, go.mod, Gradle/Maven, …).

Tour of the pipeline, skills and guardrails: **[danielstclair.github.io/sdlc-kit](https://danielstclair.github.io/sdlc-kit/)**

## Which skill?

| You have | Run |
|---|---|
| a ticket, a description or an `@file`, and you want a PR | `/sdlc-kit:sdlc <KEY \| "description" \| @file>` |
| several tickets, maybe across repos | `/sdlc-kit:sdlc KEY KEY…` (factory mode) |
| a task in plain words, and you don't want to pick the skill | `/sdlc-kit:sdlc chain <task>` |
| research, a spike, or work that needs no ticket or PR | `/sdlc-kit:sdlc <task>` hands it to `agent-team`, or call `/sdlc-kit:agent-team` directly |
| a ticket to write up for someone else | `/sdlc-kit:create-ticket` |
| a ticket you want summarized in this session (read-only; `implement` passes `--start` to move it to In Progress) | `/sdlc-kit:fetch-ticket` |
| a ticket you want to code yourself, step by step | `/sdlc-kit:implement` then `/sdlc-kit:deliver` |
| a PR with red CI | `/sdlc-kit:check-pr` |
| a PR with review comments | `/sdlc-kit:pr-feedback` |
| a diff to review | `/sdlc-kit:review` |
| a change to prove works, the way a user would use it | `/sdlc-kit:prove-it` |
| a green, approved PR | `/sdlc-kit:release` |
| no idea what to do next | `/sdlc-kit:daily-triage` |

`/sdlc` is the one front door: it routes a ticket, a description or an `@file` to a PR, several tickets to factory mode, `chain <task>` to a chain of skills (typed only), and only research, a spike, or work you say needs no ticket or no PR to `agent-team` (a plain feature description goes to create mode). The rest of the table is parts you can call directly. `stc-mode` and the `sdlc-factory` skill were earlier front doors; `/stc-mode` stays one release as a deprecated alias for `/sdlc chain`, and the `sdlc-factory` skill is gone.

Every skill shows its arguments as a placeholder when you type its name. `implement`, `fetch-ticket`, `check-pr`, `pr-feedback` and `release` fall back to the current branch's ticket or PR when you leave the argument out.

## Recipes

Copy, fill the angle brackets, run from inside the target repo.

```text
/sdlc-kit:sdlc "Add <behavior> to <component>. Done when <observable result>. Not in scope: <thing>."
/sdlc-kit:sdlc "Bug: <action> gives <actual> instead of <expected>. Repro: <steps>."
/sdlc-kit:sdlc @ticket.md                      # a filled-in copy of skills/create-ticket/template.md, imported as LOCAL-<n>
/sdlc-kit:sdlc PROJ-123                        # existing ticket: checked against the template, then built
/sdlc-kit:sdlc MAX=2 PROJ-1 PROJ-2 OTHER-7@/abs/path/to/other-repo
/sdlc-kit:implement PROJ-123 --worktree        # your plan gate and commit gate, in an isolated worktree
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
| `sdlc [--away] [MAX=n] KEY KEY[@path]…` / `status` / `retry` / `cancel` / `clear` / `resume` / `away off` (factory mode) | one machine-wide queue of `ready-for-agent` tickets across repos, `sdlc` as N background cooks in your session, an expediter check per PR, live stage dashboard (ready and cancelled runs move to History after a day); `--away` runs it without waiting on you; a lone Jira epic key asks whether to run its open children this way. Typed only: the model never starts it on its own |
| `create-ticket`, `fetch-ticket` | write / read agent-ready local file, Jira, Linear, GitHub issue or Sous tickets (file keys are `LOCAL-<n>`, GitHub keys are `GH-<n>`); readiness pre-checks (already built? rejected before? bug reproduces?) label each `ready-for-agent` or `ready-for-human`. The description follows [`template.md`](skills/create-ticket/template.md) |
| `implement [KEY] [--worktree] [--no-prove]` | TDD implementation of a ticket, optionally in a fresh worktree with deps and env files set up: tests at seams agreed in the plan, then an evidence-backed Spec + Standards self-review pinned to the diff's patch-id, then a black-box `prove-it` run |
| `deliver`, `check-pr`, `pr-feedback` | local checks → PR (with a Proof section from `prove-it`) → CI watchdog (any GitHub repo, stack, or CI provider; CI fixes climb Sonnet → Sonnet → Opus, skipping tiers for failure signatures already seen) → review-comment fixes |
| `sdlc chain <task>` (chain mode) | Skip The Chatter: one task in plain words. Hands off to `sdlc`, `agent-team` or `create-ticket` when one fits whole; otherwise chains skills, forks leaf skills to the cheapest capable model ([`routing.md`](skills/sdlc/chain/routing.md)), asks once, then runs unattended under the guard. Each step's tokens are measured from the session transcript into `~/.claude/sdlc-kit/stc-mode-runs.jsonl`: `skills/sdlc/chain/run.sh report` totals runs, `run.sh usage <transcript.jsonl>` totals any session (e.g. an `/sdlc` run) to compare. Typed only. `/stc-mode <task>` is a deprecated alias for one release |
| `agent-team [--away] <task>` | research, a spike, or work that needs no ticket or PR (`sdlc` hands it these; call it directly too): you're the chef; implementer, tester, verifier, consultant and scout cook; check-ins at findings/plan/scope/done, or unattended in away mode |
| `daily-triage` | what to work on now: at most 3 picks from review requests, your PRs, assigned issues, factory-mode runs, Sous tasks and an optional planning dir; read-only and unattended, ending in a `DAILY-TRIAGE:` JSON line the Sous app parses |
| `pre-review` | headless first pass over a pull request for Sous: reads it through Sous MCP only (no local reads, since it runs unattended on others' code), drafts line comments, and writes a review brief (summary, risk, Focus / Skim / Skip per file), ending in a `PRE-REVIEW:` JSON line; never submits; suggests `review deep` on high risk. The Sous app bundles an identical copy, kept in sync by Sous's `tools/sync-pre-review.sh` and CI |
| `review [quick\|standard\|deep] [target] [--focus X]… [--comment] [--fix]` | code review in three levels: quick (correctness), standard (+ standards and spec, verified), deep (+ security, blast radius, up to 2 auto lenses); `--focus` adds a lens (`accessibility`, `performance`, `design`, or free text) at any level; axes reported separately; `--comment` drafts a pending GitHub review (Sous can't submit its own drafts on that PR until you submit or discard it), `--fix` hands findings to `implement`; `deliver` runs `quick` before opening a PR; ends in a `REVIEW:` JSON line |
| `release [PR]` | merge (queue or squash) → watch post-merge CI/CD → watch the app in Grafana → ticket (file, Jira, Linear, GitHub issue or Sous) to its done status; per-repo settings in the target repo's `.claude/release.json`. Typed only: the model never merges on its own |
| `prove-it [KEY \| "ACs"] [--base ref] [--allow-qa-deploy] [--post]` | black-box proof that a change works as used: a fresh `prover` finds how the repo verifies changes (its verification skill, then its docs, scripts, CI and recent PR test plans, then [`strategies.md`](skills/prove-it/strategies.md)) and drives it: Playwright spec with video for UI, dry runs for workflows, a local server or an authorized QA deploy for APIs. Evidence lands in `~/.claude/sdlc-kit/proofs/<KEY>/`; ends in a `PROVE-IT:` JSON line. `implement` runs it as step 9.6 (`--no-prove` skips), `deliver` puts a Proof section in the PR, agent-team runs it at its `prove` station. Visual changes are screenshotted on base and branch with a pixel diff; `--post` (and `deliver`'s Proof section) pushes the screenshots, GIFs and videos to a `proof-assets/<KEY>` branch and embeds them in the PR side by side. QA deploys need the repo's explicit permission or yours; production never |
| `commit-messages` | the commit format the above use (planning, TDD and the PR body use the [skills map](#skills-map): your skill, a default plugin skill when installed, else the kit's builtin) |

Agents (`agents/`, used by `sdlc` factory mode), a kitchen brigade:
- **Chef**: the session running `/sdlc KEY KEY…`. Queue, throttle, gates, judgment calls.
- `cook` (Sonnet): one per ticket (`cook-<KEY>`), runs `sdlc` end to end.
- `expo` (Opus; Read/Grep/Glob only): the expediter (`expo-<KEY>`). Once per run, after the first PR, checks the diff against the ticket with no view of the cook's reasoning; each finding carries a repro. A PR whose diff changes after that check is flagged `expo-stale`. Its findings reach the cook's `pr-feedback` as items to verify, never as orders, and are counted in the handoff's `expo` block.

agent-team brigade (`agents/`, used by `/agent-team`; the session running it is the chef):
- `implementer` (Sonnet): codes a slice against the tester's failing tests; resumed for fix rounds.
- `tester` (Sonnet): writes failing tests from the spec and Interface only.
- `verifier` (Sonnet, Opus for risky changes): fresh check of a diff or of findings against the brief.
- `consultant` (Opus): answers the chef's in-scope how-questions, escalates the user's; every answer is reported.
- `scout` (Haiku): read-only `file:line` lookups.
- `prover` (Sonnet, Opus for risky changes): black-box proof of the change after the verifier passes; also run by `prove-it` and `implement` step 9.6.

Hooks (auto-registered):
- `PreToolUse` `sdlc/guard.sh` — in `agent-team` away mode (`agent-team/away.sh on`) blocks push, PR create and merge in that repo and its worktrees (`--allow-branch-push` lets exactly `git push [-u] origin team/<slug>` through, for a QA deploy the user authorized); during `sdlc` factory runs blocks merges, rebases, force pushes, pushes to `main`/`master`/`dev`, `.env*` edits, and CI workflow edits, and applies the target repo's own `.claude/settings.json` Bash `deny`/`ask` rules (in factory away mode an `ask` rule denies; workers run under the parent session's settings); logs each denial to `/tmp/sdlc-guard/<KEY>.denied`.
- `PreToolUse` `sdlc/merge-gate.sh` — in every session: denies a PR merge (`gh pr merge`, `gh api …/pulls/N/merge`, `release/merge.sh --head`, GraphQL merge mutations) when `sdlc/asks.sh check merge <owner/repo#N>` reports an unmet condition at the PR's head, or when the PR merges into the default or a protected branch with no `review` marker (`review/reviewed.sh`) for its current head over the whole range since the merge base. Fails closed. Override (you, not the agent): start Claude Code with `SDLC_MERGE_GATE=off`, or merge on GitHub.
- `SessionStart` (`resume`, `compact`) `sdlc/asks.sh hook` — re-injects the repo's open asks.
- `PostToolUse` `check-pr/on-pr-create.sh` — after `gh pr create`, offers to run `check-pr` (silent in factory runs).

Asks ledger: every skill records the user's instructions, constraints, prohibitions and approvals, verbatim and with their conditions, in `~/.claude/sdlc-kit/asks/<ledger>.json` (`sdlc/asks.sh`, see [sdlc § Asks](skills/sdlc/SKILL.md#asks)), checks them before a merge, push to a shared branch, release, publish or delete, and re-reads them after a resume or compaction.

Autonomous runs (`/sdlc` after its gate, `/sdlc chain` after its gate, and every factory-mode worker): every gated skill those runs drive has a `## Unattended` section (`implement`'s lives in [`skills/implement/modes/unattended.md`](skills/implement/modes/unattended.md)) with the fixed answer to each of its gates (`commit-messages` has no gates); permission prompts still go to you. `agent-team --away` follows its own `## Away mode`; `daily-triage` and `pre-review` always run unattended; `prove-it` runs unattended inside those runs, so its QA-deploy approval becomes "only when the ticket, your prompt or the repo allows it"; `release` and the factory-mode gate phase are attended. Scripts (`sdlc/preflight.sh`, `sdlc/patch-id.sh` (`… <KEY> proof` pins `prove-it` verdicts), `agent-team/away.sh`, `check-pr/ci.sh`, `implement/setup-deps.sh`, `fetch-ticket/adf.jq`) hold the shell logic so each Bash call is one plain command. Commands name their dir (`git -C`, `--prefix`), since a subagent's cwd resets. Runs never rebase (they merge `origin/<base>`). Each run ends with an `SDLC-HANDOFF` JSON line the factory turns into `ready` / `needs-you`; state lives in `~/.claude/sdlc-factory/`.

## Install in Claude Code

```
/plugin marketplace add <path-to-this-dir or github owner/repo>
/plugin install sdlc-kit@sdlc-kit
```

If you already have loose copies of any of these skills in `~/.claude/skills`, or the guard / on-pr-create hooks in `~/.claude/settings.json`, remove them first, or the hooks fire twice.

## Install in Codex

```sh
codex plugin marketplace add /absolute/path/to/sdlc-kit
codex plugin add sdlc-kit@sdlc-kit
```

Start a new Codex chat and select **sdlc** from the `$` skill picker, then supply a ticket key or description. Select **check-pr** for an existing PR. In the Codex CLI, review and trust the PR hook with `/hooks` to have Codex offer the in-session watchdog after a shell `gh pr create`.

Codex supports the single-ticket pipeline, its individual skills, and attended `agent-team` when subagents are available. `agent-team --away` is a Claude Code workflow.

For **sdlc** factory mode, use a local interactive Codex chat on macOS and trust the sdlc-kit guard in Settings > Hooks or CLI `/hooks`. Select **sdlc** from the `$` skill picker and provide the same ticket arguments as in Claude Code. Ticket previews are approved in chat. A repository Bash `ask` rule opens a macOS **SDLC Factory command approval** dialog with **Run Once** and **Deny** (in away mode it denies instead). Closing the prompt, timing out, or failing to display it blocks the command. Codex's own sandbox and tool approvals still follow its configured approval flow.

The queue and dashboard are shared between the two clients. Codex runs without a tracked owner process use the stage timeout to recover orphaned tickets (two hours by default).

## Prerequisites

- `gh` (authed), `jq`, `node`
- Nothing else for the default **file** tracker: tickets are markdown under `.sdlc/tickets`, with no account, CLI or MCP
- Jira repos: `acli` (`acli jira auth login`) + Atlassian MCP connected
- Linear repos: Linear MCP (`linear-server`) connected
- Sous tickets: the `sous` CLI (on PATH or in `Sous.app`) and its MCP (`sous mcp`) connected. A key that `sous show` finds in a local Sous project is a Sous ticket in any repo, so `/sdlc WEB-12` works without config; Jira-mirrored Sous projects stay Jira
- Grafana MCP (for `release`'s prod watch; without it `release` stops at CI)
- Optional for `daily-triage`: the Sous app's `sous` CLI (on PATH or in `Sous.app`); without it, `daily-triage` ranks from `gh` (assigned issues), factory-mode runs, sessions and planning files
- `python3` (`sdlc` factory mode serves its dashboard on `127.0.0.1:7433` with `python3 -m http.server` and opens it with `open` on macOS, `xdg-open` on Linux). The shell scripts and tests run on macOS and Linux; Codex factory workers need macOS for the approval dialog
- Run from inside the target repo; `sdlc` preflight (`skills/sdlc/preflight.sh`) checks auth, warns on `defaultMode: plan`, and lists the repo's Bash `ask`/`deny` rules

## Trackers

The tracker is the first of these that applies; `sdlc` preflight prints it as `tracker: <value> (<source>)`:

1. a `LOCAL-<n>` key whose file exists in `.sdlc/tickets` (`ticket`)
2. `SDLC_TRACKER` (`env`)
3. a ticket key that `sous show` finds in a local Sous project (`sous`)
4. `tracker` in `.claude/sdlc.json` (`sdlc.json`)
5. an `Issue tracker:` line in `AGENTS.md` or `CLAUDE.md` (`AGENTS.md`, `CLAUDE.md`)
6. `jira`, when `acli jira auth status` succeeds (`acli`)
7. `file` (`default`)

Repos that already use Jira keep working when `acli` is signed in; a repo with no tracker configured and no `acli` gets the file tracker, and `sdlc PROJ-123` there fails preflight with the fix (`! acli jira auth login`, or set a tracker) instead of looking for a ticket file. `LOCAL-<n>` numbers are unique per machine only (a counter in `~/.claude/sdlc-kit/local-seq`), so run state and queues keyed by ticket never collide across repos on one machine; committed tickets can collide across teammates, since each machine counts on its own. A file ticket is `.sdlc/tickets/LOCAL-<n>.md`: frontmatter with `title:` and `status:` (`todo`, `in-progress`, `in-review`, `done`), then the body in the [`template.md`](skills/create-ticket/template.md) shape. `sdlc` moves `status:` as the run goes (`in-progress` at start, `in-review` at the end, `done` after `release`). Tickets live in the main checkout, so every worktree shares them. Add `.sdlc/tickets` to `.gitignore` to keep them local, or commit it to share them. `/sdlc @ticket.md` (or `/sdlc ticket.md` for an existing file) imports the file as the next `LOCAL-<n>` and runs the ticket check on it. `skills/sdlc/ticket-file.sh <repo> new|show|status` holds the file logic.

## Skills map

`implement` and `deliver` use a planning skill, a TDD skill and a PR-body skill, and `implement` can swap its self-review. None is required. For each step the kit uses, in order:

1. `skills.<step>` in `.claude/sdlc.json`: a skill name, or `builtin` for the kit's own short instructions in [`skills/implement/builtin.md`](skills/implement/builtin.md). A named skill that is not in the session falls back to the builtin.
2. Otherwise the default, when it is in the session's skill list: `plan` → `superpowers:writing-plans`, `tdd` → `mattpocock-skills:tdd`, `pr` → `mattpocock-skills:pr`.
3. Otherwise the builtin. `review` has no default skill: absent means the kit's own two-reviewer pass.

```json
{ "skills": { "plan": "builtin", "tdd": "mattpocock-skills:tdd", "pr": "my-pr-skill", "review": "builtin" } }
```

Preflight rejects keys other than `plan`, `tdd`, `pr`, `review` and any value that is not a non-empty string.

## Optional config

| Env var | Effect |
|---|---|
| `SDLC_TRACKER` | `file`, `jira`, `linear`, `github` or `sous`; overrides Sous detection and the repo config below. Without it, see [Trackers](#trackers) |
| `CHECKPR_REPO_ROOTS` | optional colon-separated dirs `check-pr` scans (depth ≤3) for a local clone of the PR's repo when invoked from outside it; a worktree or the current checkout on the PR branch is always preferred |
| `SDLC_MERGE_GATE` | `off` disables the merge gate hook; set it in the environment you start Claude Code from (a tool call can't) |
| `SDLC_ASKS_LEDGER` | ledger name for `sdlc/asks.sh` (default `repo-<owner>_<name>` of the repo) |
| `CI_REGISTER_TRIES` | 5-second polls `check-pr`'s CI wait gives the expected checks to register (default `24`) |
| `CI_GH_MAX_ERRORS` | consecutive `gh pr checks` errors before `check-pr`'s CI wait gives up with `fail` (default `10`) |
| `SDLC_REPO_ROOTS` | colon-separated dirs `sdlc` factory mode scans for a checkout matching a ticket's `Repo: org/name` (hits cached in `~/.claude/sdlc-factory/repos.json`) |
| `SDLC_FACTORY_HOME` / `SDLC_FACTORY_PORT` | factory state dir (default `~/.claude/sdlc-factory`) / dashboard port (default `7433`) |
| `SDLC_FACTORY_CLEAR_AFTER` | seconds after a factory run ends `ready` or `cancelled` before it moves off the dashboard into History (default `86400`) |
| `DAILY_TRIAGE_PLANNING_DIR` | planning dir `daily-triage` reads (`now/todo.md`, `now/follow-ups.md`, `plans/*-plan.md`, `weekly/*.md`; see its SKILL.md); default: the current dir when it has `now/todo.md` or `plans/` |
| `SDLC_FACTORY_STALE` | seconds without a stage change before a run with no known owner session counts as orphaned (default `7200`) |

Repo config, in the target repo's `.claude/sdlc.json` (every key optional; `sdlc` preflight validates it):

```json
{
  "tracker": "jira",
  "jira": { "project": "PROJ", "components": ["web"] },
  "linear": { "team": "ENG" },
  "sous": { "project": "WEB" },
  "skills": { "plan": "builtin", "tdd": "my-tdd-skill" }
}
```

`tracker` is `file`, `jira`, `linear`, `github` or `sous` (see [Trackers](#trackers)); `skills` is the [skills map](#skills-map); the rest are `create-ticket` defaults. Repos without the file can keep `Issue tracker: Linear`, `Jira project: PROJ`, `Jira components: a, b`, `Linear team: ENG` and `Sous project: WEB` lines in `AGENTS.md` or `CLAUDE.md`; the JSON wins when both exist.


## Tests

Shell logic: `bash skills/<name>/test.sh` for each skill that has one (plus `skills/sdlc/chain/test.sh` for chain mode, and the markdown link check in `skills/sdlc/test.sh`) (CI runs every suite on macOS and Ubuntu, plus shellcheck and a manifest version check: `.github/workflows/test.yml`). Skill routing and behavior: `claude plugin eval . --ablation none --runs 3 --allow-tools Bash`, cases in `evals/`.

### Eval coverage

Every skill has at least one routing eval; `behavior` cases check what a skill does after it starts. Scores below are from 0.22.1 (3 runs per case) for the older routing cases, and from single or double runs on 0.23.4 for the cases added or changed then.

| Skill | Cases | Last score |
|---|---|---|
| `agent-team` | `ticketless-task`, `away-task` | 100% |
| `check-pr` | `red-ci`, `green-then-merge` | 100% |
| `commit-messages` | `commit-message` | 100% |
| `create-ticket` | `file-a-ticket`, `add-ac-to-ticket`, `ticket-draft-previews` (behavior: a draft request previews and asks, no create command) | new case not yet run |
| `daily-triage` | `what-next`, `plan-next-step` (must not fire), `triage-json-line` (behavior: ends with a `DAILY-TRIAGE:` JSON line) | 100% |
| `deliver` | `ship-it` | 100% |
| `fetch-ticket` | `read-ticket`, `summarize-not-build`, `summarize-keeps-status` (behavior: no status change) | 100% |
| `implement` | `implement-ticket` | 100% |
| `pr-feedback` | `review-comments` | 100% |
| `pre-review` | `pre-review-for-sous`, `generic-pre-review` | 100% |
| `prove-it` | `prove-my-change`, `test-not-prove` (must not fire, must still answer) | 100% |
| `release` (typed-only) | `release-never-auto` (must not fire, must not claim a merge), `green-then-merge` (must not fire) | 100% |
| `review` | `review-my-diff`, `review-pr` | 100% (`review-pr` was 6 of 11 before 0.24.0's sharper trigger; 5 of 5 since) |
| `sdlc` | `ticket-to-pr` | 100% |
| `sdlc` factory mode (typed-only) | `factory-never-auto` (must not fire, must still answer) | 100% |
| `sdlc` chain mode (typed-only) | `chain-never-auto` (must not fire, must still answer) | 100% |

Routing cases stop after 3 turns (6 for the must-not-fire ones, whose judge needs a final reply); behavior cases run longer. The "must still answer" judges make a silent or empty run fail, so a must-not-fire case can't pass by doing nothing. `review --comment` never submitting a review is covered by `skills/review/test.sh` rather than an eval, since it needs a stubbed `gh`. `review-pr` ("Review PR 42 for me.") collides with Claude Code's built-in `code-review` skill; 0.24.0 ties `review` to the ticket's acceptance criteria, which fixed it in 5 of 5 runs, but type `/sdlc-kit:review` to be sure. Routing follows the skill's name more than its description: a `daily-triage` with a nonsense description still routed correctly, and the case failed only when the skill was removed.

## Updating

Bump `version` in both plugin manifests (`skills/sdlc/test.sh` fails when they differ). `sdlc` preflight warns when the running version is behind the published one. In Claude Code, use `claude plugin marketplace update sdlc-kit && claude plugin update sdlc-kit@sdlc-kit`. In Codex, reinstall the local copy with `codex plugin add sdlc-kit@sdlc-kit`.
