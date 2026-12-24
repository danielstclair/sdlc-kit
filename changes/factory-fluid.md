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
