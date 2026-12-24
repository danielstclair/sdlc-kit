### Added

- `/sdlc pick`: finds tickets for the software factory. A read-only `scoper` agent checks open tickets against the base branch and sorts them into good to run, stale and needs detail; only the ones you choose get `factory-ready`.
- The factory scopes a ticket before cooking it. A stale or unclear one ends `needs-you` before any code is written; `/sdlc retry KEY` runs a stale one anyway and checks an unclear one again. For a good one the scoper (Opus) writes the brief the cook works from, and picks the cook's model.

### Changed

- Factory-mode cooks run on Opus. Sonnet cooks only small routine tickets the scoper has briefed, where a test, type check or lint shows quickly whether each step is right.

### Fixed

- `daily-triage` no longer suggests a ticket the factory is about to take from a watched repo, shows labels on Sous tasks, says when the factory is draining, and shows tickets left queued while it is off.
- The guard stops a factory run from putting `factory-ready` on a ticket with `gh`, `sous`, `acli` or the kit's own scripts.
- Labels written as a YAML block list in a local ticket are read.
