### Added
- The factory runs dependent GitHub tickets in order: a ticket waits, without a slot or a strike, until every issue it is blocked by is closed, and tickets others wait for go first. It reads GitHub's "blocked by" links and `Blocked by #N` lines in the body. `/sdlc status` and the dashboard name what a ticket waits for, including loops and blockers nobody queued.
