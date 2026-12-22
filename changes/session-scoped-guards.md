### Changed

- `agent-team --away`, `/sdlc chain` and factory guards cover only the Claude Code session that armed them. Another session in the same repo can push, open and release PRs as normal. A factory run's own ticket branch stays guarded for every session, and runs armed without a session id (Codex, Antigravity) still guard the whole repo.
