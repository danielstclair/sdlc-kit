### Added

- sdlc config moves to `.sdlc/config.json` (`.claude/sdlc.json` is still read), plus a user-level `~/.config/sdlc-kit/config.json`. Files merge, repo over user; `skills/sdlc/config.sh` reads them and preflight validates each.
- `commands` config key pins a repo's `test`, `lint`, `typecheck` and `build` commands.
- `skills/implement/detect-commands.sh`: one call resolves all four commands from config, then manifests, and returns the command lines of the agent docs and CI files as hints, so `implement`, `deliver` and `create-ticket` no longer read those files whole.

### Changed

- Tracker order: a `tracker` in the user config ranks after a repo's `Issue tracker:` line and before signed-in `acli`.
