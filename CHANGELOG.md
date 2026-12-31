# Changelog

All notable changes to sdlc-kit. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow the plugin manifests.

## Unreleased

## 0.37.1 - 2026-12-31

### Changed
- `implement` makes it work, then makes it good: every failing test first, then all the code, a local checkpoint commit, one review with one batch of fixes, one full suite, and the proof last, on the code that ships. Before, it ran the suite before its self-review and again after any fix. Fix and review mode take their whole list as one batch too.
- A test changes only when the spec does. Mockups and a person's design feedback count as spec; what an agent would prefer doesn't.
- UI changes with mockups are checked against them, screen by screen. A fix only about appearance is proven by a screenshot instead of an automated test, and cosmetic mismatches left after two batches are listed in the PR.
- `/sdlc chain` fixes medium findings, and low ones whose fix changes code or docs, and takes a list of bugs with no ticket as one batch.

## 0.37.0 - 2026-12-31

### Added
- `design-loop`: critiques an artifact, page or local UI and improves it until every axis is 9 or above. It reuses the reactions you already gave, asks once for the rest with options drawn from the design, then runs without you and posts progress. Accessibility and exits are pass/fail, and so is Fit, an optional check that the design belongs with your existing design system or screens; everything else is judged against your taste.
- `design-critic` agent: uses the rendered design and grades it with evidence. `evals/design-critic` holds a page with planted flaws to test it on.

### Changed
- The Codex and Antigravity plugin descriptions list every skill, the Claude one adds `commit-messages`, and the Codex one names local markdown tickets.
- The run guards and the merge gate match a command's parsed words, not its text: a merge, push, rebase or PR create named only inside a quoted message, an `echo` or a `grep` pattern is no longer denied.
- During a run, a Bash command that leaves the repo with `cd <dir with no run> && …` is checked against the run of the session's working directory.
- During a run, each command on a Bash line is judged against its own directory: its `-C <dir>` (or other dir flag) when it has one, otherwise every `cd`/`pushd` target on the line and the session's working directory. Only a line that starts with a plain `cd <repo> &&` (or `;`, or a newline) leaves the working directory out. A push that is denied only because the line moves between directories is sent back as "not a hard stop", with the `git -C <worktree> push` form to run on its own.
- The merge gate looks a bare `gh pr merge <N>` up in the directory `gh` runs in, and denies it, asking for `--repo`, when the line could run it in more than one repo.
- During a run, a line whose merges, pushes, rebases or PR creates act on more than one run is sent back as "not a hard stop", to be split into one Bash call per run. Other commands on the line do not count. A repo rule uses the settings and log of the run whose repo it belongs to.
- The `asks` and `review` guards are on by default: in every session a PR merge is denied while a recorded ask is unmet, or, into the default or a protected branch, without a review of the current change. `/sdlc-kit:guards off asks review` switches them off; a guard you had already switched off stays off.
- The factory asks for a review when the `review` guard holds a merge for want of one, instead of waiting for someone to notice.
- `land` is now a mode of `release`: type `/sdlc-kit:release --until-clean [PR…]`. It does what `/sdlc-kit:land` did: reviews and fixes each PR until a round finds nothing medium or higher, then merges them in stack order, asking nothing between your request and the report. Unfinished runs carry over.
- `sdlc` loads less per run: the guard, tracker, resume, epic and less common asks rules moved into side files it reads only when they apply.
- Factory mode loads less per turn: the tick, messages, state, Codex notes, batch gate steps and the description of what the switched-on factory does by itself moved out of `factory.md` into files under `skills/sdlc/factory/`, read only when they apply.
- `implement`, `deliver` and `check-pr`'s CI fixes follow the repo's own verification rules: the full suite is what the repo asks for on a change, a suite it says to hold off on never runs locally, and a feature's end-to-end test runs alone where the repo wants that.
- One review per diff: `implement`'s self-review now has a Correctness reviewer beside Spec and Standards, all on Opus, and `deliver` reuses it in place of `review standard` when that review found nothing to fix, `patch-id.sh check` says the diff is still the same, whitespace included, and nothing is uncommitted. A review that led to a fix, a changed diff, a branch `implement` never reviewed, or a configured `skills.review` skill is reviewed by `deliver` as before.

### Fixed
- The run guards and the merge gate no longer miss `gh -R <repo> pr merge`, `gh pr --repo <repo> merge`, tabs or a line continuation between words, a quoted `gh`, a git alias given with `-c alias.<name>=…`, a quoted refspec such as `'HEAD:main'`, or a combined short flag such as `-uf`.
- A run can no longer write, move or remove the guard switches (`$SDLC_KIT_HOME/guards`) or its markers in `/tmp/sdlc-guard` from Bash (`rm`, `mv`, `cp`, `tee`, `truncate`, `sed -i`, a redirect, `find -delete`); the kit's own scripts (`run.sh finish`, `away.sh off`, `guards.sh on`) still do.
- A run can no longer get a push or rebase from a base branch past the guard by naming another repo first (`git -C <other repo> status; git push`, `(cd <other repo> && ls); git push`), nor skip the guard from a directory with no run by doing the same before a command in a run's worktree.
- A command on a later line of a quoted or `$'…'` script (`bash -c $'# note\ngh pr merge 12'`) is no longer hidden by a comment on an earlier line.
- The guard switches and run markers are also protected behind `//`, `/./`, a trailing `/.` and `name/../` in the path.
- A script handed to a shell as `bash -ce '…'`, `bash -c -- '…'`, a here-string (`bash <<< '…'`), an `echo … | bash` pipe or a `trap`, and a `$(…)` on a line of an unquoted heredoc, are read as commands again.
- A run can no longer change the guard switches or its markers with the Write or Edit tool.
- An edit is judged against the run of the edited file's worktree again, not the session's working directory.
- A repo's own Bash rules apply only to the commands that run in that repo, so `rm x; git -C <other repo> status` is no longer stopped by the other repo's rule.
- The asks hold of a switched-on factory run sees a push made through `-c alias.<name>=push`, and an alias that shadows a git command (`-c alias.push=status push`) no longer hides the real one.
- The merge gate checks an API merge whose path is quoted (`gh api -X PUT "repos/<owner>/<repo>/pulls/<N>/merge"`) and reads an attached `-R<owner/repo>`.
- Reading a file after `cd` into the guard or kit directory with `2>/dev/null` on the line is no longer denied as tampering.
- The `sdlc` and `commit-messages` descriptions no longer contain `<…>` placeholders, which the claude.ai plugin upload rejects as XML tags.

### Removed
- The `land` skill. Use `release --until-clean`.
- The deprecated `stc-mode` alias. Use `/sdlc chain <task>`.

## 0.36.0 - 2026-12-25

### Added
- `/sdlc decide on|off`: the factory takes its open choices to the consultant before it asks you. Off by default, twice per run at most, and a question there does not count towards the three that drain the factory. Permissions change only through switches you type: `/sdlc tell` refuses text that grants the factory more freedom, and the factory's own session can't switch anything on.
- When Claude Code refuses the factory's merge step, you are notified once with the exact line to type, and `/sdlc status` and the dashboard show since when merging is blocked.
- The factory holds a ticket while a running run or an unmerged PR of one changes one of the same files. A stopped run holds files only while it has work, and never holds the ticket it waits for.
- A factory run that waits for your answer or for another ticket gives its slot back and goes on later with its notes, the findings of the expediter included.
- A factory run cut off by the usage limit goes on by itself after the reset, in a batch too, and nothing new starts before it. It waits for a reset days ahead too. A run cut off three times while others get through asks you, and a limit without a reset time is told once. `/sdlc on` lifts the pause.
- `/sdlc off` prints a summary: rounds, failed full checks, waiting time and open questions.
- `board.sh add` puts an issue on the GitHub Projects board.
- One full test run at a time per machine: the factory, `land`, `deliver` and `implement` wait for each other, up to an hour. A crashed run gives its turn back at once.
- Each checkout gets 20 test ports of its own; the first is in `SDLC_TEST_PORT` during a full run.
- `commands.retest` in the sdlc config: a command that runs one test. With it the factory sorts a failed full run before it asks you: tests that fail on the base too become tickets, on your GitHub project when the repo has one, the branch's own go back to its cook, and when all pass alone one more full run decides. A merge still needs one clean full run.
- `"worktree": {"env_files": false}` in a repo's sdlc config says there are no env files to copy, so setting up a worktree never searches for `.env*` files.
- The self-review's Spec reviewer and the expediter both try a short list of cases on every change: two of the same thing, a different order, none, already finished, and half-typed text when the screen closes.
- The prover starts what it tests with a temporary home folder (`prove-env.sh home` and `run`), and never runs the installed app or network tools such as Tailscale.
- `deliver` and `/sdlc pick follow-ups` put the follow-up issues they open on the repo's GitHub project board, when it has one.
- The asks ledger closes an approval of only a merge or push by itself once every PR it targets is merged or closed (`asks.sh settle`, after a resume or compaction and in `release`). `asks.sh check` still reads it, so a reopened PR is held to the same conditions.

### Changed
- The factory files the parts of a split ticket without a question only when their acceptance criteria are exactly those of the ticket; otherwise it asks about the difference, and files that plan only after your `yes <number>` for it.
- The scoper also judges size by files and screens (over about 25 files means split), stops at a question it already asked, and never runs tools that reach the network or an installed app.
- Where your asks want a review before the factory merges, it brings in the base first and starts the review and the full test run together, on the same commit. `land` brings in the base before its first review.
- A review of a PR no longer expires because the base branch changed the lines next to it. Only the PR's own added and removed lines, their files, modes, renames and binary content count, and they must sit exactly where the base's changes put them.
- An unattended run resolves a merge conflict with the base branch when both changes can stand, then tests and reviews the result again. It stops only when they can't.
- The expediter names every search that failed, and what it leaves unchecked, instead of treating it as no match. The factory shows it next to the number of findings.
- The prover reports after 60 minutes what is proven and what isn't. A partial proof is never a pass: an unattended run ends needing you, with the unproven criteria named.
- `land`, and the local checks it runs, ignore untracked system files (`.DS_Store`, `Thumbs.db`, `desktop.ini`) and name every other file that holds a PR up.
- Review fixes follow the repo's changelog convention: a fragment where it keeps them, never the changelog itself.
- The asks ledger lists prohibitions and constraints first. Sessions that write to it at the same moment no longer lose an ask.
- During a run the guard also refuses to switch the factory, `merge`, `decide` or `triage` on in other spellings, from another directory, or by writing the switch files.
- A push the guard refuses for its form, such as one chained with other commands, is answered with the exact single command to run instead. It names a worktree only when the push came from that run's own.

## 0.35.0 - 2026-12-24

### Added
- `github.ready` can be a list, so the factory takes tickets from more than one board column, like `["Backlog", "To Do"]`.
- sdlc config moves to `.sdlc/config.json` (`.claude/sdlc.json` is still read), plus a user-level `~/.config/sdlc-kit/config.json`. Files merge, repo over user; `skills/sdlc/config.sh` reads them and preflight validates each.
- `commands` config key pins a repo's `test`, `lint`, `typecheck` and `build` commands.
- `skills/implement/detect-commands.sh`: one call resolves all four commands from config, then manifests, and returns the command lines of the agent docs and CI files as hints, so `implement`, `deliver` and `create-ticket` no longer read those files whole.
- `/sdlc triage on` in a watched GitHub repo lets the factory pick work by itself: when slots are free it scopes issues you wrote but did not label, and runs the clear ones that fit one small PR. Issues that are unclear, outdated, too big, or touch auth, payments, data migrations, deleting data or CI workflows come back as questions in `/sdlc status`, without a strike. A PR of such a run whose diff touches one of those areas waits for your release even with `/sdlc merge on`. Off by default; `/sdlc triage off` stops it.
- The factory runs dependent GitHub tickets in order: a ticket waits, without a slot or a strike, until every issue it is blocked by is closed, and tickets others wait for go first. It reads GitHub's "blocked by" links and `Blocked by #N` lines in the body. `/sdlc status` and the dashboard name what a ticket waits for, including loops and blockers nobody queued.
- A prohibition in the asks ledger can carry an exception for the factory (`asks.sh except-factory`): a run of the switched-on factory may push its own ticket's branch and open its PR, and with `/sdlc merge on` the factory merges that PR into the default branch once the repo's own checks and a review the factory started pass at that commit. Your own sessions, and batches you type, stay under the rule.
- The factory splits a ticket that is too big for one PR. After the deeper look has settled what it should do, it files up to eight sub-issues of about 300 changed lines each, every one blocked by the one before, and runs them in that order on the approval of the ticket they came from. Cancelling or closing that ticket stops the parts that have not started, and the factory closes it once every part is done. A ticket auto-triage picked is never split without you: the parts are proposed as a question.
- `/sdlc pick follow-ups` splits older "Follow-ups from the review of #N" issues: a small ticket for each item worth doing, a comment for the rest, and the old issue is closed.
- `/sdlc-kit:land [PR…]` reviews and fixes each PR until a round finds nothing medium or higher, runs the repo's own checks on the exact commit, then merges the PRs in stack order. It leaves a PR out when a problem survives two fixes or after five rounds.

### Changed
- Tracker order: a `tracker` in the user config ranks after a repo's `Issue tracker:` line and before signed-in `acli`.
- README, website and guide explain the software factory in one place: how to switch it on and off, what it decides by itself, and when it asks you or merges.
- The factory looks deeper into an unclear ticket before asking you. A second scoping reads history, related tickets and docs, and when that settles it, adds the finished ticket below your text on GitHub and starts the work. Only what you alone can decide comes back as questions: answer with `/sdlc tell KEY "…"`, and the ticket is scoped with your answer. Such questions no longer count towards draining the factory.
- The factory no longer merges a PR that nothing has checked. Where GitHub ran no checks, it merges the latest base into the PR's branch, runs the repo's test, lint and typecheck commands on this machine, and merges only the commit that passed. A failure or a conflict ends the run `needs-you` with what failed. A repo needs a test command, found on its own or pinned as `commands.test`.
- A run of the switched-on factory can no longer push what your recorded asks forbid, nor change those asks, whatever the guard switches say.
- The switched-on factory's own session runs on Fable at low effort. Its workers keep their own models and effort. A factory that is already on changes over at the next `/sdlc off` and `/sdlc on`.
- The medium and low findings a review leaves are judged by a fresh verifier. Only ones worth doing become tickets, one each, labelled `review-follow-up`; minor and wrong ones become one comment on the PR. A PR that came from such a ticket files another only for a serious finding.
- `/sdlc-kit:release` has a fixed answer for each of its questions when it runs inside an unattended run that you asked to merge.

### Fixed
- Two factory commands running at the same moment could both hold its lock, and one of them lost what it wrote.
- The factory reads more ways to write `Blocked by`: task list items, numbered items, `#8/#9`, and a line that names one issue it does not wait for.
- `follow-ups.sh split` counts the items of a list that is indented as a whole, so it no longer closes an issue whose items nobody judged.
- `/land` uses a branch that is checked out in a submodule, and leaves another checkout's registration alone.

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
