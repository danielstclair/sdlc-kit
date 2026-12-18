# Changelog

All notable changes to sdlc-kit. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow the plugin manifests.

## Unreleased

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
