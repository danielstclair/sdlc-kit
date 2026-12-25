### Added

- One full test run at a time per machine: the factory, `land`, `deliver` and `implement` wait for each other, up to an hour. A crashed run gives its turn back at once.
- Each checkout gets 20 test ports of its own; the first is in `SDLC_TEST_PORT` during a full run.
- `commands.retest` in the sdlc config: a command that runs one test. With it the factory sorts a failed full run before it asks you: tests that fail on the base too become tickets, on your GitHub project when the repo has one, the branch's own go back to its cook, and when all pass alone one more full run decides. A merge still needs one clean full run.

### Changed

- Where your asks want a review before the factory merges, it brings in the base first and starts the review and the full test run together, on the same commit. `land` brings in the base before its first review.
- A review of a PR no longer expires because the base branch changed the lines next to it. Only the PR's own added and removed lines, their files, modes, renames and binary content count, and they must sit exactly where the base's changes put them.
