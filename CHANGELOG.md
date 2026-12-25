# Changelog

All notable changes to sdlc-kit. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow the plugin manifests.

## Unreleased

### Added
- `github.ready` can be a list, so the factory takes tickets from more than one board column, like `["Backlog", "To Do"]`.

## 0.34.0 - 2026-12-24

### Added
- `/sdlc tell KEY "…"` and `/sdlc tell chef "…"`: write to a factory run or to the factory from any session, or with `run.sh send` from any client. The background factory wakes within seconds. A blocked or finished run goes on with its worktree, PR and the conversation, even when its agent is gone; replies and questions show in `/sdlc status` and on the dashboard.
- Ask a run or the factory for a release in your own words. It announces the merge, waits two minutes for a "stop", and merges once checks, approvals, asks and guards allow it, without `/sdlc merge on`. A later "wait" or "not yet" wins, and unclear messages are asked back.
- `/sdlc release KEY`: merge a finished run's PR without the wait.
- PRs in a GitHub merge queue: the run stays open until GitHub merged it, and one taken out of the queue is reported and put back once.
- `/guards relaxed` (default) and `strict`: what away factory runs may do on their own.
- A factory run can't stage `.env` files, nor write to the factory as if it were you.

### Changed
- Away factory runs go on past a repo's `ask` rules, may edit CI workflows and rebase their own branch. `/guards strict` brings the denials back; a guard you switched on by name stays strict. Merges, force pushes, pushes to a base branch, `.env` files and `deny` rules stay blocked.
- When a PR's diff changes after the expediter checked it, the factory sends it back for one second look instead of only warning.
- A guard denial that a run finished without is a warning, not a blocker.

### Fixed
- A factory run in a repo without CI ended `needs-you` with nothing to answer. It is now `ready`, with a warning, and `needs-you` always names what it needs.
- Factory runs whose PR or ticket you merged or closed yourself stayed `needs-you`. They now end `done` or `cancelled`.
- The next step shown for a blocked run named an agent that might be gone.
- Runs of the background factory did not record the process they belong to, so a crashed one was noticed only after two hours.
- A run that went on after an answer was no longer guarded and stopped showing its stage.

## 0.33.0 - 2026-12-24

### Added
- A GitHub Pages quickstart and topic guides, with interface tables for every skill and a separate factory command reference. Find it under **Docs** on the landing page.

### Changed
- The site's "Which skill?" section starts with `/sdlc` and what to type after it, how to set up a repo and switch guards, then groups the single-step skills. It and the README table now cover `/sdlc pick` and `/sdlc on`.

## 0.32.0 - 2026-12-23

### Added
- `/sdlc pick`: finds tickets for the software factory. A read-only `scoper` agent checks open tickets against the base branch and sorts them into good to run, stale and needs detail; only the ones you choose get `factory-ready`.
- The factory scopes a ticket before cooking it. A stale or unclear one ends `needs-you` before any code is written; `/sdlc retry KEY` runs a stale one anyway and checks an unclear one again. For a good one the scoper (Opus) writes the brief the cook works from, and picks the cook's model.

### Changed
- Factory-mode cooks run on Opus. Sonnet cooks only small routine tickets the scoper has briefed, where a test, type check or lint shows quickly whether each step is right.

### Fixed
- `daily-triage` no longer suggests a ticket the factory is about to take from a watched repo, shows labels on Sous tasks, says when the factory is draining, and shows tickets left queued while it is off.
- The guard stops a factory run from putting `factory-ready` on a ticket with `gh`, `sous`, `acli` or the kit's own scripts.
- Labels written as a YAML block list in a local ticket are read.

## 0.31.2 - 2026-12-23

### Fixed
- `/sdlc on` no longer fails with "Added folder not trusted: ~/.claude/sdlc-factory".

## 0.31.1 - 2026-12-23

### Added
- A first-run guide for the software factory in `docs/reference.md`.

### Changed
- The label that lets the software factory run a ticket is now `factory-ready`, not `factory`. Relabel tickets you had marked for it.

## 0.31.0 - 2026-12-23

### Added
- `/sdlc on` and `/sdlc off`: a software factory you can switch on for any repo. A background session takes tickets you labelled `factory` from every watched repo's tracker (file, GitHub, Jira, Sous, Linear), two at a time, to ready PRs. `off` drains, `off now` stops at once, and either leaves nothing armed. Three tickets in a row that need you drain it.
- GitHub Projects boards: set `github.project` in `.claude/sdlc.json` and the factory takes labelled issues from the board's ready column in priority order; cards move to In Progress, In Review and Done as the work does.
- `/sdlc merge on`: lets the factory merge its own ready PRs. Off by default.

### Fixed
- Starting factory mode from inside a worktree queues the repo's main checkout, so parallel runs no longer share a worktree.
- A factory run's repo stays guarded when a `gh` command names it from another repo's directory.
- On macOS, several expired runs now leave the queue for History together; they used to stay queued and be copied to History on every command.
- A factory run is not started twice when its background session moves to a new process.

## 0.30.0 - 2026-12-23

### Added
- Native Antigravity (`agy`) plugin support: `.antigravity-plugin/plugin.json`, root `hooks.json`, Antigravity runtime support in `guard.sh`, `merge-gate.sh`, `asks.sh`, `on-pr-create.sh` and `factory/run.sh`, native Antigravity subagent frontmatter in `agents/*.md` (keeping Claude Code agent definitions in `.claude-plugin/agents/*.md`), and `skills/antigravity.md` runtime notes.
- `guards`: a switch for every guard, one by one or all at once (`/sdlc-kit:guards off push`, `on review`, `off all`, `reset`), live from the next tool call. An unattended run can't switch its own guards off.
- `release --no-review`: releases a PR without a review when you ask for it. Every other check stays, the skip is recorded as a skip and holds for that head only, and the report says so.
- `asks.sh allow`: when you ask for something a rule of yours leaves to you ("don't merge unless I ask"), your request is recorded as the exception for that action on that PR at that head, so `release` can merge it. A flat "never" still blocks.
- `taste-test`: audits a feature or a whole app the way a user meets it. Maps journeys and alternate branches, checks function, UX and accessibility, tracks coverage in `.audits/`, compares runs to catch regressions, and writes a self-contained `report.html` with an ordered action plan. Read-only unless you ask for `fix`.

### Changed
- `implement`: one human gate, the plan. Commits without asking; base branch and test command are asked only when they can't be detected. Step 10 reports and points at `/deliver`.
- `deliver`: runs the resolved checks without confirming them. Chained from `implement`, it opens the PR as a draft instead of gating on the preview; unattended runs still open it ready.
- `pr-feedback`: bot-only feedback applies the default verdicts without the gate.
- `prove-it`: keeps an essential proof spec in the e2e suite without asking.
- `check-pr` hook: a one-line hint after `gh pr create` instead of a question.
- The merge gate is off by default. Switch on `asks` (merges must meet the conditions you recorded) and `review` (merges into the default or a protected branch need a review) separately: `/sdlc-kit:guards on asks review` restores the old behavior.
- `release` requires a review only while the `review` guard is on; with it off, it marks unreviewed PRs "no review" in the table and the report.
- `release`: reviews whatever commits on a PR have not been reviewed yet, before merging. After fixes are pushed, that is the fix commits, not the whole PR; merges of the base branch are left out and the earlier review's open high findings are rechecked. Rewritten history gets a full review.
- `agent-team --away`, `/sdlc chain` and factory guards cover only the Claude Code session that armed them. Another session in the same repo can push, open and release PRs as normal. A factory run's own ticket branch stays guarded for every session, and runs armed without a session id (Codex, Antigravity) still guard the whole repo.

### Fixed
- The merge gate resolves a PR through the REST API first, so a merge is no longer refused when only `gh pr view` (GraphQL) fails.
- `check-pr`: a 403 from the branch rules API (private repos on a free plan) no longer counts as a required check.

## 0.29.0 - 2026-12-18

### Added
- `release` takes several PRs (`release 15 16 18`, `release --ready`): one precheck pass, one confirmation (none when your request named the PRs), merges in stack order with stacked PRs retargeted or rebased, and post-merge watches in parallel.
- `release/bump.sh` cuts the version at release from changelog fragments (`changes/*.md`, one per PR) and anything under `## Unreleased`; PRs no longer bump the version or edit the changelog, so they stop conflicting with each other. Configured by `version` in `.claude/release.json`.

### Changed
- A review survives a rebase that keeps the change: `review/reviewed.sh` stores the patch-id of the PR's diff, and the merge gate accepts it at a new head.
- `deliver` always runs a `standard` review before opening the PR (no longer skipped after `implement`'s self-review) and records it on the PR, so `release` needs no review of its own. In a repo with `version` in `.claude/release.json` it writes the PR's changelog fragment.
- `release` runs when you ask to merge or release named PRs; it is no longer typed-only. It still never runs on its own initiative.
- Only high-severity review findings block a release: the review marker records how many are open and the merge gate denies while any are. `deliver` files medium and low ones as one follow-up issue.

## 0.28.3 - 2026-12-18

### Changed
- In a repo whose Actions workflows are all disabled, `check-pr`'s `ci.sh wait` returns `none` after one look, and `release`'s `watch-ci.sh` returns `RESULT=no_runs` with `ACTIONS=disabled` at once, instead of waiting out their grace periods. Required checks still count.

## 0.28.2 - 2026-12-18

### Changed
- `asks.sh check` gates an action only with asks that name it (`actions` holding it or `*`), and an ask whose targets are `*` or empty covers only its own ledger's repo, so one repo's asks no longer block another's pushes.
- A push the user asks for while attended needs no asks check; `agent-team --away` pushes stay blocked by its guard, and other unattended runs still check before pushing to a shared branch.
- Asks recorded before this release with empty `actions` (which used to mean every action) no longer gate anything. Re-record any that should gate, naming the action.
- Repo names in targets are compared case-insensitively.

## 0.28.1 - 2026-12-18

### Added
- Outcome benchmark (`evals/outcome/`): five seeded-ticket fixture repos, each run with and without the kit, scored by a hidden acceptance test inside a network-less, read-only Docker sandbox. Reports pass rate, median tokens and how often the agent asked the user. No results yet.

### Changed
- The routing eval command in `docs/reference.md` passes `--tag routing --tag behavior`, so the outcome cases stay out of it.

## 0.28.0 - 2026-12-17

One front door.

### Added
- `/sdlc chain <task>`: chain mode, moved from `stc-mode` with its per-step token measurement kept. Typed only.
- `/sdlc` hands research, spikes and no-ticket work to `agent-team`.
- Markdown link checker (`skills/sdlc/links.py`) covering the README, docs, CONTRIBUTING, CHANGELOG, skills and agents, run by `skills/sdlc/test.sh` in CI.
- LICENSE (MIT), CONTRIBUTING, CHANGELOG, `docs/reference.md`, `docs/comparison.md` and `docs/example-ticket.md`.

### Changed
- README opens with the pitch, a 30-second install, a first-win recipe and a demo slot; env vars, config, prerequisites, Codex details, eval coverage, hooks and the agent roster moved to `docs/reference.md`.
- `sdlc` and `implement` load their mode bodies (fix, review, worktree, unattended, autonomous, pass, report, test-command) on demand instead of inline.
- `stc-mode` is a typed-only deprecated alias for `/sdlc chain`, kept one release.
- `ticket-file.sh` forces base 10, writes status atomically and handles empty frontmatter and CRLF; preflight fails a `LOCAL` key with no ticket file.

### Removed
- The `sdlc-factory` skill. Factory mode is `/sdlc KEY KEY…`.

## 0.27.0 - 2026-12-17

### Added
- File tracker: with no tracker configured, tickets are markdown files under `.sdlc/tickets`, keyed `LOCAL-<n>` (unique per machine), with no account, CLI or MCP.
- `/sdlc @ticket.md` imports a file as the next `LOCAL-<n>`.
- Skills map: `skills` in `.claude/sdlc.json` picks the planning, TDD, PR-body and review skills; the default plugin skill is used when installed, else the kit's `builtin.md`. No plugin is required.
- Preflight prints `tracker: <value> (<source>)`.

### Changed
- The default tracker is Jira only when `acli` is signed in, else the file tracker.

### Fixed
- Lock-free `LOCAL` claims, top-level clean-tree checks, linked worktrees of submodules, a Jira-key preflight failure with the fix, an existing `LOCAL` ticket beating `SDLC_TRACKER`.

## 0.26.1 - 2026-12-17

### Changed
- `create-ticket`: an explicit ask to file is the approval. Preview only for drafts, overwrites, `sdlc`'s run gate, or a draft that reverses the ask.

## 0.26.0 - 2026-12-16

### Added
- Asks ledger (`sdlc/asks.sh`): the user's asks kept as state, checked before a merge, push, release, publish or delete, and re-read after a resume or compaction.
- Merge gate hook (`sdlc/merge-gate.sh`) in every session: denies a merge with an unmet ask or no review marker for the PR's current head (`review/reviewed.sh`).

## 0.25.1 - 2026-12-16

### Fixed
- `release`: the pre-merge watch decides a merge-queue failure by queue membership, so a re-enqueued PR is no longer reported against its old run and a cancelled run no longer waits out the 90-minute timeout.

## 0.25.0 - 2026-12-16

### Added
- `prove-it --post` and `deliver`'s Proof section embed screenshots, GIFs and videos in the PR (`pr-evidence.sh`, a `proof-assets/<KEY>` branch). Visual states are shown base against branch with a pixel diff.

## 0.24.0 - 2026-12-16

### Changed
- Readability and cohesion pass: `sdlc` dispatch is a first-match table, Jira commands moved to `create-ticket/trackers/jira.md`, `review` trigger tied to the ticket's acceptance criteria (the `review-pr` routing eval went from 6 of 11 to 5 of 5), agent prompts tightened, manifests carry the repository URL.

## 0.23.4 - 2026-12-16

### Added
- CI on macOS and Linux for every suite, plus shellcheck, a manifest version check and a skill-name check.
- Behavior evals and must-still-answer judges for must-not-fire cases.

### Fixed
- Linux compatibility in `patch-id.sh`, status and the dashboard opener.

## 0.23.3 - 2026-12-16

### Fixed
- Dependency setup without `.nvmrc` or `nvm`, relink exit codes, paginated CI feedback with one decision per reviewer, `stage.sh` repo detection, an empty diff in `patch-id.sh`, GNU `date` fallback in `daily-triage`.

## 0.23.2 - 2026-12-16

### Fixed
- Guard bypasses, pinned merges, shell-safe replies.

## 0.23.1 - 2026-12-16

### Changed
- `review --comment` drafts a pending GitHub review instead of Sous drafts.

## 0.23.0 - 2026-12-16

### Added
- Factory mode away mode, a MAX prompt, epic dispatch, and day-old runs moving to History.

## 0.22.1 - 2026-12-16

### Added
- Routing evals for every skill.

## 0.22.0 - 2026-12-15

### Added
- `prove-it` and the `prover` agent: black-box proof of a change with evidence.

## 0.21.0 - 2026-12-15

### Added
- `stc-mode` router skill.

### Changed
- `sdlc-factory` folded into `sdlc`.

## Earlier

- GitHub Pages site (2026-12-15).
- 0.19.0 (2026-12-15): the first commit in this history.
