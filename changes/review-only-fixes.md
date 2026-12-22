### Added

- `release --no-review`: releases a PR without a review when you ask for it. Every other check stays, the skip is recorded as a skip and holds for that head only, and the report says so.
- `asks.sh allow`: when you ask for something a rule of yours leaves to you ("don't merge unless I ask"), your request is recorded as the exception for that action on that PR at that head, so `release` can merge it. A flat "never" still blocks.

### Changed

- `release`: reviews whatever commits on a PR have not been reviewed yet, before merging. After fixes are pushed, that is the fix commits, not the whole PR; merges of the base branch are left out and the earlier review's open high findings are rechecked. Rewritten history gets a full review.
