# Factory state, throttle and dashboard

Read from [`../factory.md`](../factory.md) **State** only when you need what a path under `$H` holds, what a stage means, how `claim` throttles and arms the guard, or how the dashboard is served.

| Path | Meaning |
|------|---------|
| `queue` | `KEY<TAB>abs-repo-dir<TAB>batch-id` per line |
| `stage/<KEY>` | `queued → preflight → implementing → pr-open → ci → at-the-pass → fixing-review → reporting → ready \| needs-you \| failed \| cancelled \| done \| split` (`reporting` is the cook's last stage; `finish` turns it into `ready` or `needs-you`; `done` = its PR merged or its ticket closed; `split` = it runs as its parts, and closes when the last one does) |
| `runs/<KEY>.json` | owner PID when available, start/end, parsed `SDLC-HANDOFF` (PR, diffstat, CI, findings, verify steps, `ticket`), `files` (what the scoper listed and the PR changes), `blockers`, `warnings` |
| `expo/<KEY>.*` | the pass: `ticket.md` + `diff` the expediter reads, `patch` the diff's patch-id, `json` its findings until the cook's `pr-feedback` takes them (`taken.json`); kept for the resume notes until the run is ready |
| `logs/<KEY>.log` | the worker's final report. Older runs kept as `<KEY>.<timestamp>.log`; `.denied` lists guard denials |
| `state.json` | everything above in one file; the dashboard reads it |
| `history.jsonl` | tickets archived by `clear`, or automatically once `ready` (and neither in a merge queue nor being released), `done` or `cancelled` for more than `SDLC_FACTORY_CLEAR_AFTER` seconds (default 86400, one day); `needs-you` and `failed` runs stay queued for `retry` |
| `repos.json` | `{"org/name": "/abs/path"}` cache for repo resolution |
| `chain/<KEY>` | `/sdlc chain` handed this ticket over: `run.sh fix-bar <KEY>` prints `chain`, and its cook keeps to that fix bar. Queueing the key again clears it |
| `max`, `lock`, `dashboard.url`, `dashboard.pid` | throttle, claim lock, live dashboard |
| `messages.jsonl`, `inbox/<KEY\|chef>/` | every message both ways; those not answered yet (`.new` until a chef has read them) |
| `intents.jsonl`, `release/<KEY>` | what each message meant for which run, with the words it rests on; the release announced for a run and when it is due |
| `listen/<factory\|session>`, `resume/<KEY>.md` | the PID of a chef's `run.sh wait`; the notes a cook goes on from |
| `mode`, `watch`, `chef`, `strikes`, `automerge`, `decide`, `since` | the switch: `on` or `draining` (absent = off), watched repos, the factory session's id, tickets in a row that needed you, merge and decide settings, when it was last switched on (`summary` counts from there) |
| `merge-blocked`, `limit` | since when Claude Code refuses the merge step, which commands, and in which session; until when the usage limit stops claims |
| `recheck.pid` | the local checks running before a merge, one PR at a time, and only while no other session has the machine's full test run (`deliver/full-run.sh`); results are in `~/.claude/sdlc-kit/checks/<sha>.json`, with a `.log`; `<sha>.ci` means GitHub ran checks on that PR before, so a merge waits up to ten minutes for them to start again. The test turn is a kernel lock that ends with its holder, so commands started under it get fd 9 closed (`9>&-`), and functions a subshell with `exec 9>&-`: bash 3.2 would else hand them the lock |
| `refs/sdlc-recheck/<branch>`, `refs/sdlc-deps/<branch>` | in the ticket's repo: the base merge a recheck made and has not pushed, so the next one goes on from it; the commit whose dependencies the checkout holds while they may not be the branch's own |
| `closed-prs`, `unread-prs` | PRs of runs in `history.jsonl` that are merged or closed, so they hold no file and GitHub is not asked again; those GitHub gave no answer about, which keep holding. Both are read before `claim` and `scope` take the lock |
| `triage`, `auto/<KEY>` | the repos with auto-triage on, and the queued tickets it took: no label approved those |
| `scope/<KEY>.json`, `.md` | the scoper's last verdict and brief, good for 3 days (`GH-<n>` files also carry a checksum of the repo dir). `retry` keeps a good verdict, goes on with a planned split, runs a stale ticket anyway, and has any other scoped again. A split keeps its planned parts, and the numbers of those already filed, in `.parts/` next to it |

**Throttle**: `bash $RUN claim [--factory] [MAX]` prints `KEY<TAB>dir` for each queued key this session may start, keeping at most `MAX` live runs across every session on the machine. `--factory` takes only the tickets `intake` queued, and only while the factory is on; without it, claim leaves those alone. Factory tickets, and those retried while it is off, get a third column: what to do next. A run is live while its owner process is. Codex uses the no-owner rule, which considers the run live while its stage file changed in the last `SDLC_FACTORY_STALE` seconds (default 2h). Claiming writes `/tmp/sdlc-guard/<KEY>.unattended`, which arms the guard and marks the run as a factory run, and `factory-<KEY>.run`, which arms it across the ticket's repo; `finish` and `cancel` remove both.

**Dashboard**: `$H/www/` (the page and a link to `state.json`, nothing else) served on `127.0.0.1:${SDLC_FACTORY_PORT:-7433}` (random port if taken), polling `state.json`. `bash $RUN dashboard` starts it once and prints its URL; a live one is reused and never reopened. Every `run.sh` command moves `ready`, `done` and `cancelled` runs that ended more than a day ago off the dashboard into its History section.
