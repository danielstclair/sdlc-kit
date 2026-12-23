### Added

- `guards`: a switch for every guard, one by one or all at once (`/sdlc-kit:guards off push`, `on review`, `off all`, `reset`), live from the next tool call. An unattended run can't switch its own guards off.

### Changed

- The merge gate is off by default. Switch on `asks` (merges must meet the conditions you recorded) and `review` (merges into the default or a protected branch need a review) separately: `/sdlc-kit:guards on asks review` restores the old behavior.
- `release` requires a review only while the `review` guard is on; with it off, it marks unreviewed PRs "no review" in the table and the report.
