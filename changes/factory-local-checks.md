### Changed
- The factory no longer merges a PR that nothing has checked. Where GitHub ran no checks, it merges the latest base into the PR's branch, runs the repo's test, lint and typecheck commands on this machine, and merges only the commit that passed. A failure or a conflict ends the run `needs-you` with what failed. A repo needs a test command, found on its own or pinned as `commands.test`.
