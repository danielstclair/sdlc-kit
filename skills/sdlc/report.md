# Report (phase 5)

1. Factory run: Read `/tmp/sdlc-guard/<KEY>.denied` (missing file = no denials); each line goes under `Needs you`. Leave the markers: `run.sh finish` reads and removes them.
   Any run whose latest proof is partial (`unproven` in the `PROVE-IT:` line, or `Proof: … partial` in the branch's commits with no fuller proof since): each unproven AC goes under `Needs you` and in the handoff's `blockers` (`AC<n> not proven: <why>`, fix `prove it by hand, or say to go on without it`), unless the user said to go on without it.
2. `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh done <KEY>`.
3. Plain `/sdlc` with CI `pass` and nothing under `Needs you` (the factory's `finish` does this for its runs): forget the run's state, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh clear <KEY>` and `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh sig-clear <repo> <pr>`. Otherwise keep it for a resumed run.

4. Move the ticket to **In Review**. Bookkeeping, never a blocker: record `moved` (did the move succeed) and the resulting `status` for the handoff's `ticket`. None matches → `moved: false`, note it in the report.
   - **Jira:** `getTransitionsForJiraIssue`, then apply (`transitionJiraIssue`, by transition **id**) the one whose target status name contains "Review" (e.g. transition "Ready for Review" → status "Peer Review"). Match on the target status, never on the transition name.
   - **Linear:** `list_issue_statuses` (`team`: the issue's team), pick the status whose name contains "Review", apply with `save_issue` (`id: <KEY>`, `state: <status id>`).
   - **GitHub:** an issue has no status: the open PR's `Closes #<n>` is the link. `moved: true` when the PR body has that line; report the status as `In Review (PR open)`. Then `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/board.sh <REPO> move <KEY> review` for its card, when the repo has a board; report what it prints.
   - **File:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <REPO> status <KEY> in-review`; `moved: true` and the status `in-review` when it exits 0.
   - **Sous:** from `mcp__sous__list_projects`, the first lane, in the task's project's lane order, whose name contains "Review"; apply with `mcp__sous__update_task` (`id: <KEY>`, `status: <lane name>`). No such lane → leave the status, `moved: false`.
5. Print the report and, when the tool exists, send a short `PushNotification` (done + PR URL):

```
SDLC: <KEY> — <summary>
Ticket:   <ticket URL>  (<status>)
PR:       <url>
Worktree: <path>  — after merge: git worktree remove <path>

Round │ CI │ applied │ skipped │ needs-human
...

Needs you:
- <needs-human items with their open question>
- <guard / permission denials, verbatim>
- <remaining local test failures>
- <CI still red after final round>
- <manual T#s to check by hand>
```

Ticket URL: Jira `<JIRA_SITE>/browse/<KEY>`; Linear the issue's `url` (`get_issue`); GitHub `https://github.com/<owner/repo>/issues/<n>`; Sous has no URL: print `<KEY> (Sous)`; file prints `<REPO>/.sdlc/tickets/<KEY>.md`. Omit `Needs you` when empty.

6. The report's last line is the machine-readable handoff, one line of compact JSON (factory mode parses it; `ready` needs `pr`, no `blockers`, `needs_human: 0`, and its own check that the PR is open, not a draft, with no failing or pending checks; a repo without CI and `ticket.moved: false` are only warnings. Give every open question a `needs-human` finding or a blocker of its own: that text is what the user is asked):

```
SDLC-HANDOFF: {"key":"<KEY>","pr":"<url or empty>","diffstat":"<git diff --shortstat origin/<base>...HEAD>","ci":"pass|fail|none|pending","ticket":{"moved":true,"status":"<status or null>"},"review":{"rounds":0,"applied":0,"skipped":0,"needs_human":0},"expo":{"findings":0,"applied":0,"skipped":0},"findings":[{"item":"<file:line — one line>","result":"applied|skipped|needs-human"}],"verify":["<manual T# or step to check by hand>"],"blockers":[{"blocker":"<exact blocker>","fix":"<exact fix>"}]}
```
