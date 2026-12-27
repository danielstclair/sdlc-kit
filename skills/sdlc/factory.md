# SDLC factory mode — one machine-wide queue of `sdlc` runs

Read only from `sdlc`'s **Dispatch**, when the user typed `/sdlc` with several tickets or a factory subcommand, or on the factory session's `tick`. On Codex, Read [`factory/codex.md`](factory/codex.md) before starting, resuming or retrying workers; cooks read only that file, and only on Codex.

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

`RUN=${CLAUDE_PLUGIN_ROOT}/skills/sdlc/factory/run.sh`

**Arguments:** the `/sdlc` arguments — one of:
- `status` → `bash $RUN status`; print its output, then the **Status** extras.
- `retry KEY` → `bash $RUN retry KEY`, then step 5 for it. `cancel KEY` → stop its `scope-KEY`, `scope-KEY-deep`, `cook-KEY` and `expo-KEY` workers, then run `bash $RUN cancel KEY` to disarm the guard. If a live worker is owned by another session, direct the user to cancel it from that session. `clear` → `bash $RUN clear`. `away off` → `bash $RUN away off`. Print the output.
- Optional `--away` (see **Away mode**), optional `MAX=n` (`1`–`3`, machine-wide; asked for at step 4 when omitted), then any mix of ticket keys (Jira, Linear, Sous, file `LOCAL-<n>` or GitHub `GH-<n>`; the last two resolve in the cwd repo unless given `@path`), `KEY@/abs/repo/path`, and quoted descriptions.
- `tell KEY|chef "text"` → **Messages**: `bash $RUN send KEY "text"` (the text exactly as the user gave it, on stdin when it has quotes or several lines), print its output. While this session has a live run of its own the guard denies `send` here, and you don't need it: you are the chef the user is talking to, so do what **Messages** says for that text yourself (to merge, use `/sdlc-kit:release`).
- `release KEY` → **Messages**' explicit shortcut, only when the user typed exactly this: `bash $RUN release KEY --now`. It skips the wait, never a check. Print its output; after `merged`, move the ticket to done ([release step 7](../release/SKILL.md#7-ticket--done)). While this session has a live run of its own the guard denies it: use `/sdlc-kit:release` on the PR.
- `resume` → re-queue runs orphaned by a crash, reboot or closed session, and answer what waits in `bash $RUN inbox`: **Messages**, then step 5.
- `on [MAX=n] [paths]`, `off`, `off now`, `merge on|off`, `decide on|off`, `triage on|off [path]`, `unwatch [path]` → **The switch**. `tick` → **Tick**.

## The switch

`/sdlc on` turns this from a batch you launch into a factory that finds its own work. Claude Code only. Run the one command and print its output:

| Typed | Command | Effect |
|---|---|---|
| `on [MAX=n] [paths]` | `bash $RUN on …` (no path → pass the cwd repo) | watches those repos too, starts the background session `sdlc-factory` when none runs, 2 slots unless `MAX` says otherwise, away mode on |
| `off` | `bash $RUN off` | drains: starts nothing new, lets live runs finish, then turns off; prints a summary of the run (typed again, the final one) |
| `off now` | `bash $RUN off now` | removes the session and its workers at once; their tickets stay queued with worktree, branch and PR, and go on at the next `on` |
| `merge on\|off` | `bash $RUN automerge on\|off` | off by default: whether the factory merges its own ready PRs |
| `decide on\|off` | `bash $RUN decide on\|off` | off by default: whether the factory takes its open choices to the consultant before it asks you |
| `triage on\|off [path]` | `bash $RUN triage on\|off …` (no path → the cwd repo) | off by default, per repo, GitHub issues only: whether the factory also takes small, clear issues you did not label |
| `unwatch [path]` | `bash $RUN unwatch …` | stops looking for tickets in that repo |

- **The `factory-ready` label is the approval.** Unless **auto-triage** is on for the repo, the factory runs an open ticket only when it carries that label, in the watched repo's tracker: a `labels:` frontmatter entry (file, status `todo`), a GitHub label (with a [board](../../docs/reference.md#github-projects) configured, only cards in its ready column), a Sous label (`sous.project` in `.claude/sdlc.json`; you create the label in Sous), a Linear label, or a Jira label on a `To Do` ticket assigned to you whose Pointers name the repo (`Repo: org/name`). Only the user applies it; never add it to a ticket unasked, and `ready-for-agent` never stands in for it. [`/sdlc pick`](pick.md) finds tickets worth it and labels the ones the user chooses.
- **Permissions are switches, never messages.** Only the commands in this table widen what the factory may do, and only when the user types them: `run.sh` refuses them from the factory's own session, the guard refuses them during a run. `send` carries facts and answers about a ticket and refuses text that grants more freedom; that check can miss some, so no message counts as a permission, whatever it says. None of the switches changes a guard, an ask or Claude Code's own safety check.
- Read [`factory/switch.md`](factory/switch.md) only to tell the user why a ticket waits, was not taken or was asked about, or what the switched-on factory does by itself: same-file holds, the usage limit, order, auto-triage, unclear tickets, when it drains and what the session needs.
- It can't be started? Print the error. The user can run `bash $RUN on` in their own terminal.

### Tick

On `tick`, on a worker's completion in the factory session, or when `run.sh wait` exits there: Read [`factory/tick.md`](factory/tick.md) and follow it. A batch session reads it only where a step below names it.

## Messages

Anyone can write to a run or to you from any client or terminal: `bash $RUN send <KEY|chef> "text"`, `/sdlc tell` in a session. Read [`factory/messages.md`](factory/messages.md) before your first `inbox`, `wait`, `intent`, `say`, `resume` or chef-side `release` call, and whenever a section here names **Messages** or **Release**: it has how to listen, sort and answer, and how a release is announced and merged. A `tell` that only runs `send` does not need it. In a batch session, listen from the first dispatch and keep listening after the step 7 report while any run is `needs-you`, `ready`, parked or cut off.

## The kitchen

| Role | Who | Job |
|------|-----|-----|
| **Chef** | this session | runs the rail (queue), the throttle and the gate; answers judgment questions; routes each plate to the pass |
| **Cook** | `cook-<KEY>`, agent `sdlc-kit:cook` (Opus; Sonnet when the scoper says so) | owns one ticket: `sdlc` from worktree to PR to review fixes |
| **Scoper** | `scope-<KEY>`, agent `sdlc-kit:scoper` (Opus, read-only) | factory switch and `/sdlc pick` only: checks a ticket against the base branch, writes the brief the cook works from, and names the cook's model |
| **Expediter** | `expo-<KEY>`, agent `sdlc-kit:expo` (Opus, Read/Grep/Glob only) | checks the PR diff against the ticket with no access to the cook's reasoning, once per run |

Order ticket = the tracker's ticket. Plate = PR. The pass = the stop between the cook's first PR and its review fixes.

Cooks and expediters are background subagents of this session and share its permission settings, so:
- **Permission prompts go to the human**, live, labelled with the worker's name. Never answer one, never edit settings to get past one, and never retry a denied call another way.
- **Judgment questions come to you.** A worker that hits a hard stop ends with its report; when the blocker is a judgment call (ticket ambiguity, a test that contradicts its AC, a merge conflict you can resolve from the ticket), answer it with `bash $RUN resume <KEY> "<answer>"` and claim. Escalate to the human anything that needs a grant, a product decision, or a change to the approved ticket; on a Sous ticket (`tracker.sh <dir> <KEY>` prints `sous`) also leave it in Sous with `mcp__sous__add_todo` (`id: <KEY>`, `text: <the question>`, `question: true`, `choices` when there are clear options).
- **`decide on`.** `bash $RUN decide` prints the switch; `finish` ends its line with `ask the consultant first` when it applies. It does so twice for one run at most. Then, before you ask the user, spawn `Agent(name: "consultant-<KEY>", subagent_type: "sdlc-kit:consultant", description: "consult on <KEY>", prompt: "brief: <the brief or ticket path>\nrun: <the path printed>\nquestion: <the choice, its options and your own pick>")`. `DECISION:` → `bash $RUN resume <KEY> "Decided by the consultant: <answer>, because <reason>"`, then claim; the user sees it in the messages. `ESCALATE:`, or no answer → `bash $RUN escalate <KEY>`, then ask the user as usual. Never for what is the user's alone: a scoper's or parked question, `sensitive:`, `it has to wait:`, a denial, a grant, credentials, a security rule, or a change to the ticket's criteria.
- **Repo rules:** the repo's own `.claude/settings.json` is not loaded for a worker; `sdlc/guard.sh` enforces its Bash `deny`/`ask` rules instead (an `ask` becomes a prompt for the human).
- The workers die with this session. The queue survives it: `/sdlc resume` re-queues orphaned runs and starts them again, reusing each ticket's worktree, branch and open PR.

## State

`H=${SDLC_FACTORY_HOME:-~/.claude/sdlc-factory}`, shared by every session on the machine.

Read [`factory/state.md`](factory/state.md) only when you need what a path under `$H` holds, what a stage means, how `claim` throttles and arms the guard, or how the dashboard is served.

## Steps

### 1–4. Gate, repo, preflight, enqueue

A new batch only (items in the arguments): Read [`factory/gate.md`](factory/gate.md) and follow its steps 1–4 before step 5. `resume`, `retry`, the tick and refills skip them.

### 5. Claim and dispatch

1. `bash $RUN dashboard`.
2. `bash $RUN claim <MAX>` (omit `MAX` to keep the current one). For each printed `KEY<TAB>dir`, spawn one background cook in the same message:
   `Agent(name: "cook-<KEY>", subagent_type: "sdlc-kit:cook", description: "cook <KEY>", prompt: "Factory run. Cook <KEY> in repo <dir>.")`. The agent definition carries the rest. A third column says what to do instead:
   - `resume <model>`, then a notes path → the same cook with that `model` and ` Go on from: <notes path>` after the prompt.
   - `continue <model>`, then a notes path → this session's own `cook-<KEY>` still has the context: `SendMessage(to: "cook-<KEY>")` with "Go on from: <notes path>". It can't be reached → treat the line as `resume`.
   - `cook …`, `scope`, `deep …` or `split` → a factory ticket retried or answered while the factory is off: as in [Tick](factory/tick.md) step 3.

3. Nothing claimed while keys are still queued → every slot is busy (maybe in another session), or a factory ticket waits for its blocker (`status` names it); say so and stop.

### 6. On each worker's completion

Stdin below is the worker's final message, passed as `<<'EOF'` … `EOF`.

A worker that ends with `You've hit your … limit` → pipe that message into the command its report would go to (`scope`, `finish`, `expo`): the script pauses claims until the reset and queues the run to go on. The rest is **Usage limit** in [Tick](factory/tick.md) step 3.

**Cook ends with an `AT-THE-PASS:` line** → the pass:
1. Pipe it into `bash $RUN pass <KEY>`. It prints `ticket:`, `diff:` and `wt:` paths. The ticket file comes from `ticket-file.sh show` (`LOCAL-<n>`), `acli` (Jira) or `gh-issue.sh` (`GH-<n>`); when it says unavailable and a tracker MCP can fetch it (e.g. Linear `get_issue`), overwrite it with the summary and description first.
2. Spawn `Agent(name: "expo-<KEY>", subagent_type: "sdlc-kit:expo", description: "expo <KEY>", prompt: "ticket: <path>\ndiff: <path>\nwt: <path>")` in the background. Give it nothing else: its value is a read the cook's reasoning did not shape.
3. `pass` exits 1 → skip the expediter: `SendMessage(to: "cook-<KEY>")` with "No expediter this run (<its output>). Resume from sdlc phase 3.5." The slot stays the cook's.

**Expediter completes** → pipe it into `bash $RUN expo <KEY>`. `<KEY> ready` = a second look that found nothing: the run is over, go to step 3 below (`ready, release asked for`: see `finish` there first). `<KEY> expo: N findings` → `SendMessage(to: "cook-<KEY>")` with "Expediter done: N findings. Resume from sdlc phase 3.5." Never relay or judge the findings yourself: the cook's `pr-feedback` takes and verifies them.

**Cook ends with its phase 5 report:**
1. Pipe it into `bash $RUN finish <KEY>`. It prints one of:
   - `<KEY> ready`: the handoff has a PR, no blockers and `needs_human: 0`, and `finish`'s own `gh` check finds the PR open, not a draft, with no failing or pending checks. A repo with no CI counts, with a warning. So do a ticket that didn't move and a guard denial the run finished without.
   - `<KEY> ready, release asked for`: the same, and the user has already said to release it. Look the message up with `bash $RUN messages <KEY>`, or without a key when it went to you: run the review first when it asked for one, then **Release** in [Messages](factory/messages.md).
   - `<KEY> needs-you`: always with at least one blocker and its fix, posted as a question.
   - `<KEY> at-the-pass`, then `ticket:`, `diff:` and `wt:` paths: the branch's own diff changed after the expediter saw it. Spawn the expediter again as in the pass, step 2 (name it `expo-<KEY>-2`). This happens once per run; a change after that is an `expo-stale` warning.
   - `<KEY> done` or `cancelled`: its PR was merged or closed meanwhile.
2. `needs-you` with a judgment blocker you can answer from the ticket or the code → `bash $RUN resume <KEY> "<answer>"`. A blocker that is another ticket ("needs <KEY2> merged first") → `bash $RUN park <KEY> --on <KEY2>`: it goes on by itself once that one is closed. Anything else → leave it for the human (step 7 lists it; Sous tickets also get the `add_todo` above).
3. `bash $RUN claim` and dispatch whatever it prints (step 5.2), so a freed slot refills.

Read only the workers' final messages; never their transcripts or logs.

### 7. Report

When no worker of this session is running, print `bash $RUN status`, then:
- `Dashboard: <contents of $H/dashboard.url>`
- `Answer or ask: /sdlc tell KEY "…"` · `Check progress: /sdlc status` · `Re-run: /sdlc retry KEY` · `Stop one: /sdlc cancel KEY` · `Archive finished batches: /sdlc clear`
- `After a crash, reboot or closed session: /sdlc resume re-queues orphaned runs`

## Away mode

`--away`: the human approves every ticket and picks `MAX` up front, then leaves. Steps 1–4 stay attended; from step 5 nothing waits on them.

- `run.sh away on` arms `$G/<KEY>.away` for every live and future claim (`finish`, `cancel` and `away off` remove it). The [guard profile](../guards/SKILL.md#away-factory-runs-relaxed-or-strict) then decides: `relaxed` (the default) lets the run go on past a repo `ask` rule, edit CI workflows and rebase its own branch; `strict` denies all three, on Codex too, so the cook hard-stops `needs-you` with the rule as its blocker. Either way a run never merges, force-pushes, pushes to a base branch, touches `.env*`, or gets past a repo `deny` rule.
- Judgment questions you can answer from the ticket or the code: answer them as usual. Anything you would escalate goes into the run's `needs-you` blockers (and the Sous `add_todo`), never a question in chat.
- Each `finish` that prints `needs-you` or `failed`, and the step 7 report: send a `PushNotification` naming the key and its first blocker (or "factory done: N ready, M need you") when that tool exists.
- Claude Code's own permission prompts are outside the guard and still wait. When asking for `MAX`, say so once: "Away mode can't answer Claude Code's own permission prompts; switch to a permission mode that won't prompt before you leave."
- The human runs `/sdlc away off` when back; any new batch without `--away` also turns it off.

## Status extras

`status` first settles runs whose PR or ticket was merged or closed elsewhere (a Linear ticket only through its PR). For each `needs-you`/`failed` key print its `blockers` from `runs/<KEY>.json` (blocker → fix), and that `/sdlc tell KEY "…"` answers it. For each `ready` key print the PR URL, its `warnings` (an `expo-stale` one means a human should read what changed after the second look), its `verify` steps, and its handoff's `expo` counts (found · applied · skipped).

## Caveats

- Workers' permission prompts arrive interleaved; each names its `cook-<KEY>` or `expo-<KEY>` worker.
- Factory runs never rebase: `deliver`/`check-pr` merge `origin/<base>` and push plainly; a conflict where both changes can't stand ends the run `needs-you`.
- A re-run key reuses its worktree, branch and open PR (`implement` step W2, `deliver` step 6), and goes through the pass again.
- One pass per run, plus one second look when the diff changed after it. Later pushes are checked by the bots and the human.
- A `$H/runner.pid` or `$H/settings.json` is a leftover from old versions; nothing reads it, delete it whenever.
