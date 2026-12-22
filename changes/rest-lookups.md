### Fixed

- The merge gate resolves a PR through the REST API first, so a merge is no longer refused when only `gh pr view` (GraphQL) fails.
- `check-pr`: a 403 from the branch rules API (private repos on a free plan) no longer counts as a required check.
