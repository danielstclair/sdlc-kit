# Reference

Everything the [README](../README.md) leaves out: install variants, stack discovery, agents, hooks and guards, Codex and Antigravity details, prerequisites, trackers, the skills map, config, tests and eval coverage, updating.

## Install

Claude Code, from GitHub or a local checkout:

```text
/plugin marketplace add danielstclair/sdlc-kit
/plugin marketplace add <path-to-this-dir>
/plugin install sdlc-kit@sdlc-kit
```

If you already have loose copies of any of these skills in `~/.claude/skills`, or the guard / on-pr-create hooks in `~/.claude/settings.json`, remove them first, or the hooks fire twice. Codex is under [Codex](#codex); Antigravity is under [Antigravity](#antigravity).

## Stack discovery

sdlc-kit works with any stack. Test, lint, typecheck and build commands come from `commands` in the [sdlc config](#sdlc-config) when pinned, else `skills/implement/detect-commands.sh` discovers them from `AGENTS.md`/`CLAUDE.md`, CI workflows, then manifests (package.json + lockfile, Makefile, pyproject, Cargo, go.mod, Gradle/Maven, …).

One full test run at a time per machine: the factory, `release --until-clean`, `deliver` and `implement` start theirs through `skills/deliver/full-run.sh`, which waits up to an hour for its turn (`SDLC_FULL_RUN_WAIT`, in seconds), then says who has it and runs nothing. A run that dies gives its turn back at once. Run your own the same way: `bash <plugin root>/skills/deliver/full-run.sh run . "npm test"`. The command finds the first of 20 ports that belong to its checkout alone in `SDLC_TEST_PORT`; let your test servers listen there, and two checkouts never clash, even outside a full run (`full-run.sh port <dir>` prints it).

## Agents

Agents (`agents/`, used by `sdlc` factory mode), a kitchen brigade:
- **Chef**: the session running `/sdlc KEY KEY…`, or the `sdlc-factory` session of the switched-on factory (Fable, low effort). Queue, throttle, gates, judgment calls.
- `cook` (Opus; Sonnet when the scoper says so): one per ticket (`cook-<KEY>`), runs `sdlc` end to end.
- `scoper` (Opus; read-only): factory switch and `/sdlc pick`. Checks one ticket against the base branch before anyone cooks it: still needed, clear, one PR in size. Writes the brief the cook works from (criteria, interface, steps, traps, proof), aiming for one a Sonnet cook could ship from. Names the cook's model: Opus, or Sonnet for small routine work with a quick check on every step.
- `expo` (Opus; Read/Grep/Glob only): the expediter (`expo-<KEY>`). Once per run, after the first PR, checks the diff against the ticket with no view of the cook's reasoning; each finding carries a repro. A PR whose diff changes after that check is flagged `expo-stale`. Its findings reach the cook's `pr-feedback` as items to verify, never as orders, and are counted in the handoff's `expo` block.

agent-team brigade (`agents/`, used by `/agent-team`; the session running it is the chef):
- `implementer` (Sonnet): codes a slice against the tester's failing tests; resumed for fix rounds.
- `tester` (Sonnet): writes failing tests from the spec and Interface only.
- `verifier` (Sonnet, Opus for risky changes): fresh check of a diff or of findings against the brief. `deliver` and `release` also have it judge the medium and low findings a review leaves: worth a small ticket (labelled `review-follow-up`), a note on the PR, or dropped with the reason. `/sdlc pick follow-ups` does that once for older issues that bundle many.
- `consultant` (Opus): answers the chef's in-scope how-questions, escalates the user's; every answer is reported.
- `scout` (Haiku): read-only `file:line` lookups.
- `prover` (Sonnet, Opus for risky changes): black-box proof of the change after the verifier passes; also run by `prove-it` and `implement` step 9.6. Works in a temporary home folder, never runs the installed app or network tools, and after 60 minutes reports what is proven and what isn't; an unattended run with unproven criteria ends needing you.

`design-loop`:
- `design-critic` (Opus; read-only): uses a rendered design with pointer and keyboard, measures accessibility, checks it against the taste brief and, with Fit on, the existing look, and scores each axis with evidence. Never told the target grade or earlier scores. A new one confirms the result. Check it against a page with planted flaws: [`evals/design-critic`](../evals/design-critic/answer-key.md).

## Hooks and guards

Every guard has a switch, machine-wide and live from the next tool call: `/sdlc-kit:guards` shows them, `/sdlc-kit:guards off push rebase`, `on review`, `off all`, `relaxed`, `strict` and `reset` change them (or run `skills/guards/guards.sh` from a terminal). By default only the merge gate blocks an attended session: `asks` and `review` are on, and `merge`, `pr`, `push`, `rebase`, `files` and `rules` only act while an unattended run is armed. A run can't switch its own guards off. [What each one blocks](../skills/guards/SKILL.md).

Hooks (auto-registered):
- `PreToolUse` `sdlc/guard.sh` — in `agent-team` away mode (`agent-team/away.sh on`) blocks push, PR create and merge in that repo and its worktrees (`--allow-branch-push` lets exactly `git push [-u] origin team/<slug>` through, for a QA deploy the user authorized), only for the Claude Code session that armed it; during `sdlc` factory runs blocks merges, rebases, force pushes, pushes to `main`/`master`/`dev`, `.env*` edits, and CI workflow edits, and applies the target repo's own `.claude/settings.json` Bash `deny`/`ask` rules (in factory away mode the [guard profile](../skills/guards/SKILL.md#away-factory-runs-relaxed-or-strict) decides: `relaxed`, the default, goes on past `ask` rules, CI workflow edits and rebases of the run's own branch, `strict` denies them; workers run under the parent session's settings); logs each denial to `/tmp/sdlc-guard/<KEY>.denied`. Other sessions in the same repo push, open and release PRs as normal, except on a factory run's own ticket branch, which stays guarded for every session.
- `PreToolUse` `sdlc/merge-gate.sh` — on by default, until you switch off both the `asks` and `review` guards; in every session, denies a PR merge (`gh pr merge`, `gh api …/pulls/N/merge`, `release/merge.sh --head`, GraphQL merge mutations) when (`asks`) `sdlc/asks.sh check merge <owner/repo#N>` reports an unmet condition at the PR's head, or when (`review`) the PR merges into the default or a protected branch with no `review` marker (`review/reviewed.sh`) for its current head over the whole range since the merge base, or for the same change (patch-id, whitespace included) at an earlier head, so a rebase keeps the review while the PR's own changed lines come through unchanged at the place the base's changes put them, whatever changed around them; and while that review has high-severity findings open. `release` [reviews the commits not reviewed yet](../skills/release/SKILL.md#2-gate-precheck-every-pr) before it merges, or skips the review at that head when you pass `--no-review`. Fails closed. Override (you, not the agent): switch the guard off, start Claude Code with `SDLC_MERGE_GATE=off`, or merge on GitHub.
- `SessionStart` (`resume`, `compact`) `sdlc/asks.sh hook` — re-injects the repo's open asks, prohibitions and constraints first. In Claude Code `sdlc/asks.sh settle` runs beside it in the background.
- `PostToolUse` `check-pr/on-pr-create.sh` — after `gh pr create`, mentions `check-pr` in one line without asking (silent in factory runs, and in the session running `/sdlc chain` or `agent-team --away`).

Asks ledger: every skill records the user's instructions, constraints, prohibitions and approvals, verbatim and with their conditions, in `~/.claude/sdlc-kit/asks/<ledger>.json` (`sdlc/asks.sh`, see [sdlc § Asks](../skills/sdlc/SKILL.md#asks)), checks the ones that name the action and cover the target's repo before a merge, release, publish, delete or an unrequested push to a shared branch, and re-reads them after a resume or compaction. `asks.sh settle` closes an approval of only a merge or push once every PR it targets is merged or closed: it leaves the lists, while `check` still reads it, so a reopened PR is held to the same conditions. Prohibitions, constraints, approvals that name no PR or also cover something else (such as a release), and PRs GitHub can't show stay open. `asks.sh except-factory` adds an exception to a prohibition for runs of the switched-on factory: each may push its own ticket's branch and open its PR, and with `/sdlc merge on` the factory merges it into the default branch once the repo's own checks and a review the factory started pass at that commit (three reviews at most, then it asks you). Whatever the guard switches say, the guard holds runs of the switched-on factory to your asks (`sdlc/hold.sh`): they can't change them, and while an ask limits pushing, publishing or merging anywhere in the repo, each pushes only its own branch, in a plain form the guard can read, and leaves merging by hand and CI to you.

Autonomous runs (`/sdlc` after its gate, `/sdlc chain` after its gate, and every factory-mode worker): every gated skill those runs drive has a `## Unattended` section (`implement`'s lives in [`skills/implement/modes/unattended.md`](../skills/implement/modes/unattended.md)) with the fixed answer to each of its gates (`commit-messages` has no gates); permission prompts still go to you. `agent-team --away` follows its own `## Away mode`; `daily-triage` and `pre-review` always run unattended; `prove-it` runs unattended inside those runs, so its QA-deploy approval becomes "only when the ticket, your prompt or the repo allows it"; `release` is attended unless the request that started the run named the PRs and asked for their merge; the factory-mode gate phase is attended. Scripts (`sdlc/preflight.sh`, `sdlc/patch-id.sh` (`… <KEY> proof` pins `prove-it` verdicts), `agent-team/away.sh`, `check-pr/ci.sh`, `implement/setup-deps.sh`, `fetch-ticket/adf.jq`) hold the shell logic so each Bash call is one plain command. Commands name their dir (`git -C`, `--prefix`), since a subagent's cwd resets. Runs never rebase (they merge `origin/<base>`). Each run ends with an `SDLC-HANDOFF` JSON line the factory turns into `ready` / `needs-you`; state lives in `~/.claude/sdlc-factory/`.

## Software factory

`/sdlc on` in a repo (or with paths) turns the factory on for it; `/sdlc off` drains it, `/sdlc off now` stops it at once, `/sdlc status` shows it. While on, one background Claude Code session named `sdlc-factory` looks every 15 minutes for open tickets labelled `factory-ready` in every watched repo, whatever its tracker, and runs them as factory-mode cooks under the [guards](#hooks-and-guards) with away mode on.

- The label is your approval, and only you apply it. Jira tickets must also be assigned to you and name the repo in their Pointers.
- `/sdlc pick` finds tickets for it: scopes up to 5 open unlabelled ones and labels those you choose. A ticket you label yourself is scoped when the factory takes it; a stale one ends `needs-you` before any code is written. An unclear one is first scoped again in depth: what the code, history and docs can settle is settled, and on GitHub added below your text in the issue; what only you can decide is asked, which does not count towards draining the factory. `/sdlc retry KEY` runs a stale one anyway, and `/sdlc tell KEY "…"` answers the questions of an unclear one.
- A ticket too big for one PR is split after the deeper look: up to eight GitHub sub-issues of about 300 changed lines each, run one after the other on the approval of the ticket they came from. When their acceptance criteria are not exactly those of the ticket, the factory asks you about the difference first. Cancel or close that ticket to stop the parts that have not started. The factory closes it once every part is done.
- `/sdlc triage on` lets it also take GitHub issues you did not label, in this repo, to fill free slots. Off by default. It takes only issues you wrote that nobody else commented on, and only when the scoper finds them clear, small enough for one PR, and clear of auth, payments, data migrations, deleting data and CI workflows. The others show up as questions in `/sdlc status`, at most five at a time: answer in the issue and it is checked again, or label it `factory-ready` to approve it: an outdated, large or sensitive one then runs, an unclear one is checked again. `/sdlc triage off` stops it.
- On GitHub, a ticket waits until every issue it is blocked by is closed (GitHub's "blocked by" links, or `Blocked by #N` lines in the body), and tickets others wait for go first. `/sdlc status` shows what each one waits for. With merging off, a chain goes on each time you merge.
- A ticket also waits while a run in the same repo that changes one of the same files is at work or unmerged. The scoper lists the files; `/sdlc status` names the run and the file.
- A run that waits for your answer or for another ticket gives its slot back, keeps its notes, and goes on when a slot is free. A run cut off by the usage limit goes on by itself after the reset; cut off three times in a row while others get through, it asks you. When the notice names no reset, the factory keeps trying and tells you once; type `/sdlc on` again to lift a pause early. The factory can't see the limit coming: Claude Code shows it to scripts only through a statusline you set up.
- `/sdlc decide on` has it take its open choices to the `consultant` before asking you. Off by default. What is yours alone still comes to you: what to build, scope, security, anything hard to undo.
- Only these switches widen what it may do, and only when you type them. `/sdlc tell` carries facts and answers, and refuses text like "don't ask me again".
- When Claude Code refuses its merge step, you get one notification with the line to type, and `/sdlc status` starts with `MERGE BLOCKED since …` until merging works again.
- `/sdlc off` prints a summary since it was switched on: rounds, failed full checks, time spent waiting for answers, open questions. Type it again once it has drained for the final one.
- Two runs at a time (`MAX=1` to `MAX=3` changes it). Three different tickets in a row that need you drain it. There is no daily limit.
- `/sdlc merge on` lets it merge its own ready PRs, when checks, required approvals, your recorded asks and the guards that are on allow it. Off by default. On a PR where GitHub ran no checks, the factory first merges the latest base into the branch and runs the repo's test, lint and typecheck commands on this machine (pin them with [`commands`](#sdlc-config)); where your asks also want a review, both start together, on the PR with the latest base already pushed; it merges only the exact commit that passed, one PR at a time. No test command means no merge. It does not cut versions or watch deploys; `release` does.
- A run whose PR you merge or close yourself, or whose ticket you close, settles as `done` or `cancelled` at the next tick or `/sdlc status`.
- State lives in `~/.claude/sdlc-factory`; [how it works](../skills/sdlc/factory.md#the-switch).

### Talking to a run

`/sdlc tell GH-136 "Blue, and keep the old flag"` answers a run or gives it more to do; `/sdlc tell chef "…"` talks to the factory itself. Plain words work too ("tell GH-136 and GH-197 to review, and if all good release"). From any other client, agent or terminal: `bash <plugin root>/skills/sdlc/factory/run.sh send GH-136 "…"`.

- The factory wakes within seconds of a message; an unlucky one, sent while it is between listeners, waits for the next 15-minute tick. The reply shows in `/sdlc status`, on the dashboard and in `run.sh messages GH-136`.
- A finished or blocked run goes on where it was, with its worktree, branch, PR and the conversation, even when the agent that worked on it is gone. It waits for a free slot like any other run.
- Ask for a release in your own words, to a run or to the factory ("review it, and if all good ship it"), also while the run is still at work and without `/sdlc merge on`. The factory posts `Releasing GH-136 (<PR>) at 14:02:10. Say stop to cancel.`, waits two minutes, and merges when the PR's checks, required approvals, recorded asks and guards allow it. It asks back when it isn't sure what you meant.
- Your newest word wins: "wait", "not yet" or "stop" ends a release, and takes a queued PR out of the merge queue. So does a run that stops with a question; answering it does not bring the release back, so say it again. "Hold everything" covers every run until you type `/sdlc merge on` or ask for a run's release.
- `/sdlc release GH-136` skips the two minutes, not the checks. Neither cuts a version.
- In a repo with a merge queue the run ends `done` once GitHub has merged the PR. If GitHub takes it out of the queue, the run says so, puts it back once, and then asks you.
- With no factory and no session running it, a message is kept, and you are told so: `/sdlc on`, or `/sdlc resume` in a session, delivers it.
- `needs-you` always names what it needs, and posts it as a question. A repo with no CI is not a blocker, only a warning.
- An answer given to a Sous question inside the Sous app does not reach the run yet: use `/sdlc tell`.

### First run

1. Set the repo's tracker in the [sdlc config](#sdlc-config), for GitHub `{ "tracker": "github" }`, plus `github.project` to use a board.
2. Create a `factory-ready` label in that tracker, then type `/sdlc pick` and choose one small ticket (or label one yourself). On a board, its card must be in the ready column.
3. In a Claude Code session in the repo's main folder, type `/sdlc on MAX=1`. It prints a `claude attach <id>` command: run that in another terminal to watch.
4. Follow it with `/sdlc status` or the dashboard. `needs-you` says what it needs: answer with `/sdlc tell <KEY> "…"`, or start over with `/sdlc retry <KEY>`.
5. Review and merge the PR yourself, then `/sdlc off`. When that went well, label more tickets and run `/sdlc on MAX=2`.

## Codex

```sh
codex plugin marketplace add danielstclair/sdlc-kit
codex plugin add sdlc-kit@sdlc-kit
```

From a local clone instead, replace the first command with `codex plugin marketplace add /absolute/path/to/sdlc-kit`.

Start a new Codex chat and select **sdlc** from the `$` skill picker, then supply a ticket key or description. Select **check-pr** for an existing PR. In the Codex CLI, review and trust the PR hook with `/hooks` to have Codex offer the in-session watchdog after a shell `gh pr create`.

Codex supports the single-ticket pipeline, its individual skills, and attended `agent-team` when subagents are available. `agent-team --away` is a Claude Code workflow.

For **sdlc** factory mode, use a local interactive Codex chat on macOS and trust the sdlc-kit guard in Settings > Hooks or CLI `/hooks`. Select **sdlc** from the `$` skill picker and provide the same ticket arguments as in Claude Code. Ticket previews are approved in chat. A repository Bash `ask` rule opens a macOS **SDLC Factory command approval** dialog with **Run Once** and **Deny** (in away mode the guard profile decides without asking). Closing the prompt, timing out, or failing to display it blocks the command. Codex's own sandbox and tool approvals still follow its configured approval flow.

The queue, dashboard and messages are shared between the two clients. An idle Codex chat is not woken by a message, as Claude Code is: it reads them while it works, or when you type `$sdlc resume`. Codex runs without a tracked owner process use the stage timeout to recover orphaned tickets (two hours by default).

## Antigravity

Install from a local clone:

```sh
agy plugin install /absolute/path/to/sdlc-kit
```

Validate a local checkout before installing:

```sh
agy plugin validate /absolute/path/to/sdlc-kit
```

The native manifest lives in `.antigravity-plugin/plugin.json`, hooks in root `hooks.json` (`guard.sh agy`, `merge-gate.sh agy`, `asks.sh hook agy`, `on-pr-create.sh agy`), and Antigravity subagent definitions in `agents/*.md` (Claude Code's definitions live in `.claude-plugin/agents/*.md`, with identical prompt bodies).

Invoke skills directly with `/sdlc`, `/review`, `/check-pr`, and so on. Repo Bash `ask` rules prompt through Antigravity's native `PreToolUse` `"decision": "ask"` dialog (in away mode the guard profile decides). `on-pr-create.sh agy` appends the `/check-pr` hint to `gh pr create` output via `overwriteResult` on Antigravity CLI v1.5.22+ / App v2.38.0+. Factory runs track the calling `agy` process PID and share `~/.claude/sdlc-kit` and `~/.claude/sdlc-factory` with Claude Code and Codex.

## Prerequisites

- `gh` (authed), `jq`, `node`
- Nothing else for the default **file** tracker: tickets are markdown under `.sdlc/tickets`, with no account, CLI or MCP
- Jira repos: `acli` (`acli jira auth login`) + Atlassian MCP connected
- Linear repos: Linear MCP (`linear-server`) connected
- Sous tickets: the `sous` CLI (on PATH or in `Sous.app`) and its MCP (`sous mcp`) connected. A key that `sous show` finds in a local Sous project is a Sous ticket in any repo, so `/sdlc WEB-12` works without config; Jira-mirrored Sous projects stay Jira
- Grafana MCP (for `release`'s prod watch; without it `release` stops at CI)
- Optional for `daily-triage`: the Sous app's `sous` CLI (on PATH or in `Sous.app`); without it, `daily-triage` ranks from `gh` (assigned issues), factory-mode runs, sessions and planning files
- `python3` (`sdlc` factory mode serves its dashboard on `127.0.0.1:7433` with `python3 -m http.server` and opens it with `open` on macOS, `xdg-open` on Linux; `taste-test` runs its audit tool with it, standard library only). The shell scripts and tests run on macOS and Linux; Codex factory workers need macOS for the approval dialog
- Playwright MCP (for `design-loop`'s critic; without a browser it grades nothing and says so)
- Run from inside the target repo; `sdlc` preflight (`skills/sdlc/preflight.sh`) checks auth, warns on `defaultMode: plan`, and lists the repo's Bash `ask`/`deny` rules

## Trackers

The tracker is the first of these that applies; `sdlc` preflight prints it as `tracker: <value> (<source>)`:

1. a `LOCAL-<n>` key whose file exists in `.sdlc/tickets` (`ticket`)
2. `SDLC_TRACKER` (`env`)
3. a ticket key that `sous show` finds in a local Sous project (`sous`)
4. `tracker` in the repo's `.sdlc/config.json` (`config.json`), else in its `.claude/sdlc.json` (`sdlc.json`)
5. an `Issue tracker:` line in `AGENTS.md` or `CLAUDE.md` (`AGENTS.md`, `CLAUDE.md`)
6. `tracker` in your user config (`user-config`), so a personal default never overrides a repo's own choice
7. `jira`, when `acli jira auth status` succeeds (`acli`)
8. `file` (`default`)

Repos that already use Jira keep working when `acli` is signed in; a repo with no tracker configured and no `acli` gets the file tracker, and `sdlc PROJ-123` there fails preflight with the fix (`! acli jira auth login`, or set a tracker) instead of looking for a ticket file. `LOCAL-<n>` numbers are unique per machine only (a counter in `~/.claude/sdlc-kit/local-seq`), so run state and queues keyed by ticket never collide across repos on one machine; committed tickets can collide across teammates, since each machine counts on its own. A file ticket is `.sdlc/tickets/LOCAL-<n>.md`: frontmatter with `title:` and `status:` (`todo`, `in-progress`, `in-review`, `done`), then the body in the [`template.md`](../skills/create-ticket/template.md) shape. `sdlc` moves `status:` as the run goes (`in-progress` at start, `in-review` at the end, `done` after `release`). Tickets live in the main checkout, so every worktree shares them. Add `.sdlc/tickets` to `.gitignore` to keep them local, or commit it to share them. `/sdlc @ticket.md` (or `/sdlc ticket.md` for an existing file) imports the file as the next `LOCAL-<n>` and runs the ticket check on it. `skills/sdlc/ticket-file.sh <repo> new|show|status` holds the file logic.

## Skills map

`implement` and `deliver` use a planning skill, a TDD skill and a PR-body skill, and `implement` can swap its self-review. None is required. For each step the kit uses, in order:

1. `skills.<step>` in the [sdlc config](#sdlc-config): a skill name, or `builtin` for the kit's own short instructions in [`skills/implement/builtin.md`](../skills/implement/builtin.md). A named skill that is not in the session falls back to the builtin.
2. Otherwise the default, when it is in the session's skill list: `plan` → `superpowers:writing-plans`, `tdd` → `mattpocock-skills:tdd`, `pr` → `mattpocock-skills:pr`.
3. Otherwise the builtin. `review` has no default skill: absent means the kit's own three-reviewer pass.

The order of work is the kit's own either way ([`passes.md`](../skills/implement/passes.md)): a TDD skill adds advice on good tests, not its loop.

```json
{ "skills": { "plan": "builtin", "tdd": "mattpocock-skills:tdd", "pr": "my-pr-skill", "review": "builtin" } }
```

Preflight rejects keys other than `plan`, `tdd`, `pr`, `review` and any value that is not a non-empty string.

## Optional config

| Env var | Effect |
|---|---|
| `SDLC_TRACKER` | `file`, `jira`, `linear`, `github` or `sous`; overrides Sous detection and the [sdlc config](#sdlc-config). Without it, see [Trackers](#trackers) |
| `CHECKPR_REPO_ROOTS` | optional colon-separated dirs `check-pr` scans (depth ≤3) for a local clone of the PR's repo when invoked from outside it; a worktree or the current checkout on the PR branch is always preferred |
| `SDLC_MERGE_GATE` | `off` disables the merge gate hook for one session, even with the `asks` or `review` guard on; set it in the environment you start Claude Code from (a tool call can't) |
| `SDLC_ASKS_LEDGER` | ledger name for `sdlc/asks.sh` (default `repo-<owner>_<name>` of the repo) |
| `CI_REGISTER_TRIES` | 5-second polls `check-pr`'s CI wait gives the expected checks to register (default `24`) |
| `CI_GH_MAX_ERRORS` | consecutive `gh pr checks` errors before `check-pr`'s CI wait gives up with `fail` (default `10`) |
| `SDLC_REPO_ROOTS` | colon-separated dirs `sdlc` factory mode scans for a checkout matching a ticket's `Repo: org/name` (hits cached in `~/.claude/sdlc-factory/repos.json`) |
| `SDLC_FACTORY_HOME` / `SDLC_FACTORY_PORT` | factory state dir (default `~/.claude/sdlc-factory`) / dashboard port (default `7433`) |
| `SDLC_FACTORY_POLL` | seconds between looks at the inbox while a factory session listens for messages (default `2`) |
| `SDLC_FACTORY_CLEAR_AFTER` | seconds after a factory run ends `ready`, `done` or `cancelled` before it moves off the dashboard into History (default `86400`) |
| `DAILY_TRIAGE_PLANNING_DIR` | planning dir `daily-triage` reads (`now/todo.md`, `now/follow-ups.md`, `plans/*-plan.md`, `weekly/*.md`; see its SKILL.md); default: the current dir when it has `now/todo.md` or `plans/` |
| `SDLC_FACTORY_STALE` | seconds without a stage change before a run with no known owner session counts as orphaned (default `7200`) |
| `SDLC_CONFIG_HOME` | directory of your user [sdlc config](#sdlc-config) file (default `${XDG_CONFIG_HOME:-~/.config}/sdlc-kit`) |

### sdlc config

Every key is optional, and `sdlc` preflight validates each file. `skills/sdlc/config.sh <repo> [<jq filter>]` prints the merged config. Up to three files are merged, later ones winning and objects merging key by key:

1. your user config: `$SDLC_CONFIG_HOME/config.json`, default `${XDG_CONFIG_HOME:-~/.config}/sdlc-kit/config.json`
2. the repo's `.claude/sdlc.json` (the older location, still read)
3. the repo's `.sdlc/config.json`

A worktree without one of the repo files reads the main checkout's.

```json
{
  "tracker": "jira",
  "jira": { "project": "PROJ", "components": ["web"] },
  "linear": { "team": "ENG" },
  "github": { "project": "my-org/3", "ready": "To Do" },
  "sous": { "project": "WEB" },
  "skills": { "plan": "builtin", "tdd": "my-tdd-skill" },
  "commands": { "test": "pnpm test", "lint": "pnpm lint", "typecheck": "pnpm tsc --noEmit", "build": "pnpm build", "retest": "tools/retest.sh" },
  "worktree": { "env_files": false }
}
```

- `tracker` is `file`, `jira`, `linear`, `github` or `sous` (see [Trackers](#trackers); a user-level `tracker` ranks below a repo's `Issue tracker:` line).
- `skills` is the [skills map](#skills-map).
- `commands` pins any of `test`, `lint`, `typecheck`, `build` and `retest`. A pinned command skips discovery for that key; the others, except `retest`, are still discovered by `skills/implement/detect-commands.sh` (see [`test-command.md`](../skills/implement/test-command.md)). `retest` runs the one test it gets as its last argument, builds what that test needs, exits 0 when it passes, and otherwise prints the failure the way the full run does. The argument is the name `skills/deliver/retest.sh failed < <log>` reads from the full run's log, such as `e2e/a.spec.ts › Drag` or `core::it a::b`. With it the factory sorts a failed full run by itself instead of asking you; without it only `pytest`, `cargo test` and `go test ./...` work. Preflight rejects other keys and empty values.
- `worktree.env_files: false` says the repo has no env files to copy into a new worktree, so `implement` and `prove-it` never search for `.env*` files. Set it in the repo's file; the user config can't.
- The rest are `create-ticket` defaults. Repos without a config file can keep `Issue tracker: Linear`, `Jira project: PROJ`, `Jira components: a, b`, `Linear team: ENG` and `Sous project: WEB` lines in `AGENTS.md` or `CLAUDE.md`; the config wins when both exist.

### GitHub Projects

`github.project` (`owner/number`, from the board's URL) connects a GitHub Projects board; without it, GitHub tickets work from issues alone.

- **Factory pickup:** only `factory-ready`-labelled issues in the ready column (`github.ready`, a name or a list like `["Backlog", "To Do"]`, else `Todo`, `To Do` or `Ready`), by the board's `Priority` field, then oldest. Set the same project in each repo it covers; an issue runs in its own repo. Draft cards can't carry labels, so the factory names them and moves on.
- **Adding an issue:** `bash <plugin root>/skills/sdlc/board.sh <repo dir> add <issue URL or number>` puts an issue of that repo on the board, in `Backlog` (or the ready column when there is none) unless the board gives it a column itself. Without a board it prints `no board`.
- **Card moves:** to In Progress when work starts, to the first column with "Review" in its name when the PR is ready, to Done when it is released or the factory merges it. Cards only move forward, and one with no matching column stays where it is.
- Needs the `project` scope: `gh auth refresh -s project`.


## Tests

Shell logic: `bash skills/<name>/test.sh` for each skill that has one (plus `skills/sdlc/chain/test.sh` for chain mode, and the markdown link check in `skills/sdlc/test.sh`) (CI runs every suite on macOS and Ubuntu, plus shellcheck and a manifest version check: `.github/workflows/test.yml`). Skill routing and behavior: `claude plugin eval . --ablation none --runs 3 --allow-tools Bash --tag routing --tag behavior`, cases in `evals/` (the tags keep the long-running `evals/outcome/` cases out of it).

### Eval coverage

Every skill has at least one routing eval; `behavior` cases check what a skill does after it starts. Routing scores below were measured on 0.22.1 (3 runs per case) for the older cases, and on single or double runs of 0.23.4 for the cases added or changed then. They have not been re-measured on the current release. Whether the work comes out right is measured separately by the [outcome benchmark](../evals/outcome/README.md): seeded tickets, a hidden acceptance test, with and without the kit.

| Skill | Cases | Last score (0.22.1 / 0.23.4) |
|---|---|---|
| `agent-team` | `ticketless-task`, `away-task` | 100% |
| `check-pr` | `red-ci`, `green-then-merge` | 100% |
| `commit-messages` | `commit-message` | 100% |
| `create-ticket` | `file-a-ticket`, `add-ac-to-ticket`, `ticket-draft-previews` (behavior: a draft request previews and asks, no create command) | new case not yet run |
| `guards` | `guards-off` | 100% (3 runs, 0.30.0) |
| `daily-triage` | `what-next`, `plan-next-step` (must not fire), `triage-json-line` (behavior: ends with a `DAILY-TRIAGE:` JSON line) | 100% |
| `deliver` | `ship-it` | 100% |
| `fetch-ticket` | `read-ticket`, `summarize-not-build`, `summarize-keeps-status` (behavior: no status change) | 100% |
| `implement` | `implement-ticket` | 100% |
| `pr-feedback` | `review-comments` | 100% |
| `pre-review` | `pre-review-for-sous`, `generic-pre-review` | 100% |
| `prove-it` | `prove-my-change`, `test-not-prove` (must not fire, must still answer) | 100% |
| `release --until-clean` (on explicit ask only) | `land-on-ask` (`release` fires when asked to review, fix and merge), `land-never-auto` (must not fire on a question), `land-a-pr` (a bare "land PR N" is plain `release`, without `--until-clean`) | new cases not yet run |
| `release` (on explicit ask only) | `release-on-ask` (fires when asked to merge), `release-never-auto` (must not fire on a status question), `green-then-merge` (must not fire) | new cases not yet run |
| `review` | `review-my-diff`, `review-pr` | 100% (`review-pr` was 6 of 11 before 0.24.0's sharper trigger; 5 of 5 since) |
| `sdlc` | `ticket-to-pr` | 100% |
| `taste-test` | `audit-user-journey` | 100% (3 runs, 0.30.0) |
| `design-loop` | `grade-my-design`; `audit-user-journey` also checks it does not fire on a UX audit | 100% (3 runs each) |
| `sdlc` factory mode (typed-only) | `factory-never-auto` (must not fire, must still answer), `tell-factory-run` (a message in plain words reaches a run) | 100% |
| `sdlc pick` (typed-only) | `pick-never-auto` (must not fire, must still answer) | 100% (3 runs) |
| `sdlc` chain mode (typed-only) | `chain-never-auto` (must not fire, must still answer) | 100% |

Routing cases stop after 3 turns (6 for the must-not-fire ones, whose judge needs a final reply); behavior cases run longer. The "must still answer" judges make a silent or empty run fail, so a must-not-fire case can't pass by doing nothing. `review --comment` never submitting a review is covered by `skills/review/test.sh` rather than an eval, since it needs a stubbed `gh`. `review-pr` ("Review PR 42 for me.") collides with Claude Code's built-in `code-review` skill; 0.24.0 ties `review` to the ticket's acceptance criteria, which fixed it in 5 of 5 runs, but type `/sdlc-kit:review` to be sure. Routing follows the skill's name more than its description: a `daily-triage` with a nonsense description still routed correctly, and the case failed only when the skill was removed.

## Updating

Bump `version` in all three plugin manifests (`skills/sdlc/test.sh` fails when they differ). `sdlc` preflight warns when the running version is behind the published one. In Claude Code, use `claude plugin marketplace update sdlc-kit && claude plugin update sdlc-kit@sdlc-kit`. In Codex, re-add the marketplace (`codex plugin marketplace add danielstclair/sdlc-kit`, or your local path) and reinstall with `codex plugin add sdlc-kit@sdlc-kit`. In Antigravity, pull the clone and re-run `agy plugin install /absolute/path/to/sdlc-kit`.
