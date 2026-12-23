### Added

- `/sdlc pick`: finds tickets for the software factory. A read-only `scoper` agent checks open tickets against the base branch and sorts them into good to run, stale and needs detail; only the ones you choose get `factory-ready`.
- The factory scopes a ticket before cooking it. A stale or unclear one ends `needs-you` before any code is written; `/sdlc retry KEY` runs it anyway. For a good one the scoper (Opus) writes the brief the cook works from, and picks the cook's model.

### Changed

- Factory-mode cooks run on Opus. Sonnet cooks only small routine tickets the scoper has briefed, where a test, type check or lint shows quickly whether each step is right.

### Fixed

- `daily-triage` no longer suggests a ticket the factory is about to take, says when the factory is draining, and shows tickets left queued while it is off.
- A factory run can't put `factory-ready` on a ticket.
