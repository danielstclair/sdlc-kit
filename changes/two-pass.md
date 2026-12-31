### Changed

- `implement` makes it work, then makes it good: every failing test first, then all the code, a local checkpoint commit, one review with one batch of fixes, one full suite, and the proof last, on the code that ships. Before, it ran the suite before its self-review and again after any fix. Fix and review mode take their whole list as one batch too.
- A test changes only when the spec does. Mockups and a person's design feedback count as spec; what an agent would prefer doesn't.
- UI changes with mockups are checked against them, screen by screen. A fix only about appearance is proven by a screenshot instead of an automated test, and cosmetic mismatches left after two batches are listed in the PR.
- `/sdlc chain` fixes medium findings, and low ones whose fix changes code or docs, and takes a list of bugs with no ticket as one batch.
