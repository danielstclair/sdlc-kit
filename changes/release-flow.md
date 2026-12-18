### Added
- `release` takes several PRs (`release 15 16 18`, `release --ready`): one precheck pass, one confirmation (none when your request named the PRs), merges in stack order with stacked PRs retargeted or rebased, and post-merge watches in parallel.
- `release/bump.sh` cuts the version at release from changelog fragments (`changes/*.md`, one per PR) and anything under `## Unreleased`; PRs no longer bump the version or edit the changelog, so they stop conflicting with each other. Configured by `version` in `.claude/release.json`.

### Changed
- A review survives a rebase that keeps the change: `review/reviewed.sh` stores the patch-id of the PR's diff, and the merge gate accepts it at a new head.
- `deliver` always runs a `standard` review before opening the PR (no longer skipped after `implement`'s self-review) and records it on the PR, so `release` needs no review of its own. In a repo with `version` in `.claude/release.json` it writes the PR's changelog fragment.
- `release` runs when you ask to merge or release named PRs; it is no longer typed-only. It still never runs on its own initiative.
- Only high-severity review findings block a release: the review marker records how many are open and the merge gate denies while any are. `deliver` files medium and low ones as one follow-up issue.
