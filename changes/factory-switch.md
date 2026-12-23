### Added

- `/sdlc on` and `/sdlc off`: a software factory you can switch on for any repo. A background session takes tickets you labelled `factory` from every watched repo's tracker (file, GitHub, Jira, Sous, Linear), two at a time, to ready PRs. `off` drains, `off now` stops at once, and either leaves nothing armed. Three tickets in a row that need you drain it.
- GitHub Projects boards: set `github.project` in `.claude/sdlc.json` and the factory takes labelled issues from the board's ready column in priority order; cards move to In Progress, In Review and Done as the work does.
- `/sdlc merge on`: lets the factory merge its own ready PRs. Off by default.

### Fixed

- Starting factory mode from inside a worktree queues the repo's main checkout, so parallel runs no longer share a worktree.
- A factory run's repo stays guarded when a `gh` command names it from another repo's directory.
- On macOS, several expired runs now leave the queue for History together; they used to stay queued and be copied to History on every command.
- A factory run is not started twice when its background session moves to a new process.
