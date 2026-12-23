### Added

- `/sdlc pick`: finds tickets for the software factory. A read-only `scoper` agent checks open tickets against the base branch and sorts them into good to run, stale and needs detail; only the ones you choose get `factory-ready`.
- The factory scopes a ticket before cooking it. A stale or unclear one ends `needs-you` before any code is written; `/sdlc retry KEY` runs it anyway. The scoper also picks the cook's model: Sonnet, or Opus for auth, payments, data migrations or deleting data.

### Fixed

- `daily-triage` no longer suggests a ticket the factory is about to take, says when the factory is draining, and shows tickets left queued while it is off.
- A factory run can't put `factory-ready` on a ticket.
