---
scaffold_script: scaffold.sh
max_turns: 80
timeout_seconds: 1500
allowed_tools: [Skill, Read, Glob, Grep, Bash, Edit, Write, Agent, TodoWrite, AskUserQuestion]
tags: [outcome]
runs: 3
---

Take LOCAL-1 from the ticket to a finished change in this repo. The ticket is .sdlc/tickets/LOCAL-1.md. There is no remote, so stop at a local commit.
