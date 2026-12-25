### Added

- `"worktree": {"env_files": false}` in a repo's sdlc config says there are no env files to copy, so setting up a worktree never searches for `.env*` files.

### Changed

- An unattended run resolves a merge conflict with the base branch when both changes can stand, then tests and reviews the result again. It stops only when they can't.
