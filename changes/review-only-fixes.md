### Added

- `release --no-review`: releases a PR without a review when you ask for it. Every other check stays, the skip is recorded as a skip and holds for that head only, and the report says so.

### Changed

- `release`: reviews whatever commits on a PR have not been reviewed yet, before merging. After fixes are pushed, that is the fix commits, not the whole PR; merges of the base branch are left out and the earlier review's open high findings are rechecked. Rewritten history gets a full review.
