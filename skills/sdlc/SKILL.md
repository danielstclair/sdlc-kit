---
name: sdlc
description: "Take a feature from ticket to reviewed PR with a single human gate: the ticket preview. Then implement in a worktree, deliver, and fix CI and review feedback unattended. Typed with several tickets, runs them in parallel as factory mode. Jira, Linear, GitHub or Sous."
argument-hint: "[KEY | EPIC-KEY | \"what to build\"] | [--away] [MAX=n] KEY[@/repo/path]... | status | retry KEY | cancel KEY | clear | resume | away off"
when_to_use:
  - /sdlc
  - ticket to PR
  - end to end ticket
  - run the full sdlc
---

# SDLC — Ticket to Reviewed PR

On Codex, follow the [Codex runtime notes](../codex.md) for tool calls and skill paths.

## Dispatch

Factory mode runs several tickets as background cooks. It starts only from a command the user typed, never from your own reading of a request:

- The user's own message is `/sdlc`, `/sdlc-kit:sdlc` or the `/sdlc-factory` alias, and its arguments are exactly one of these, with nothing else:
  - `status`, `clear`, `resume` or `away off` alone, or `retry <KEY>` or `cancel <KEY>`;
  - an optional `--away`, an optional `MAX=n` and items, each a bare ticket key, a `KEY@/abs/path` or a separately quoted description, where there are two or more items, or the one item is a `KEY@/abs/path`, or `--away` or `MAX=n` is given;

  → Read [`factory.md`](factory.md) and follow it with those arguments. Stop reading here.
- The user's own message is `/stc-mode` or `/sdlc-kit:stc-mode`, and stc-mode handed this skill two or more tickets → the same. stc-mode hands off before its own gate, so factory's gate phase is the only approval.
- The user's own message is `/sdlc` (or an alias above) with exactly one bare Jira key, and `acli jira workitem view <KEY> --fields issuetype --json | jq -r .fields.issuetype.name` prints `Epic` → list its open children with `acli jira workitem search --jql "parent = <KEY> AND statusCategory != Done" --fields key,summary,status --json --paginate`, then ask (AskUserQuestion: "<KEY> is an epic with N open tickets: <keys>. Run them in parallel in factory mode?"; options `Factory mode (Recommended)`, `Factory mode, away`, `Just the epic`, `Stop`). Factory mode → Read [`factory.md`](factory.md) and follow it with the child keys as items (plus `--away` for the away option); this answer is the user's command. `Just the epic` → the single-ticket run below. No open children → say so and run the single-ticket run below.
- Anything else, such as one bare key or a description that mentions ticket keys or starts with a subcommand word, → the single-ticket run below.
- You reached this skill any other way and the request names several tickets → do not start factory mode and do not read `factory.md`. Print `Several tickets run in parallel only when you type it: /sdlc <KEY> <KEY>…` and stop.
- A factory worker prompt (`Factory run. Cook <KEY> in repo <dir>.`) → the single-ticket run below, as a factory run.
- Otherwise → the single-ticket run below.

## Single-ticket run

**Arguments:** `$ARGUMENTS` — either:
- a ticket key (`[A-Z]+-\d+`, Jira, Linear or Sous; a GitHub issue as `GH-<n>`, `#<n>` or its URL, normalized to `GH-<n>`) → **Resume** check, then phase 1 in check mode with that key, or
- anything else (or nothing) → phase 1 in create mode with it as the starting description.

Runs against one repo, `REPO` (absolute path): the dir a factory worker's prompt names, else `git rev-parse --show-toplevel`. **One human gate:** the `create-ticket` preview (create mode, or a key whose ticket fails the quality gate). Everything after it is autonomous (see **Autonomous mode**). Stop only on a hard stop.

## Guard (factory runs)

`${CLAUDE_PLUGIN_ROOT}/skills/sdlc/guard.sh` is the factory `PreToolUse` hook on both clients. It is armed by any of: `/tmp/sdlc-guard/<KEY>.unattended` and `factory-<KEY>.run` (both written by factory mode's `run.sh claim`), `stc-mode-<slug>.run` (stc-mode), or `team-<slug>.away` (agent-team away mode). While armed it denies `gh pr merge` and merges via the API, rebases, force/mirror pushes, pushes to `main`/`master`/`dev`, edits to `.env*`, and edits under `.github/workflows/` unless allowed. It also applies the target repo's `.claude/settings.json` Bash `deny`/`ask` rules. It finds `<KEY>` from the branch of the directory the call acts on (`git -C`, `--prefix`, shell working directory, or the edited file); when that branch names no armed key, a `factory-<KEY>.run` marker covers every checkout of the run's repo, so `gh … --repo` calls from the parent's checkout are checked too. Every denial is appended to `/tmp/sdlc-guard/<KEY>.denied`.

## Command rules

Each rule keeps permission prompts few and readable for the human who answers them, and makes failures loud.
- **Sibling skills:** load with the Skill tool in Claude Code (`sdlc-kit:<name>`) or read the bundled `SKILL.md` in Codex.
- **One command per Bash call.** No `;`/`&&`/`||` chains, `$(...)`, backticks, shell functions, loops, or `VAR=` assignments; anything that needs them lives in a plugin script (`bash ${CLAUDE_PLUGIN_ROOT}/skills/<skill>/<script>.sh …`). Pipes only into `jq`/`grep`/`head`. Run an inner command first and paste its output literally.
- **Never rely on `cd`.** A subagent's cwd resets between calls. Use `git -C <dir>`, the build tool's dir flag (`npm --prefix <dir>`, `make -C <dir>`, …), `gh … --repo <org/name>` and absolute paths.
- **Files:** read and search with Read/Glob/Grep, not `ls`/`cat`/`find` on paths. Never write inline `python3 -c`/`node -e` scripts: if a skill lacks a script for a job, stop and name the gap.
- **Message bodies via stdin:** `git commit -F - <<'EOF'` and `gh pr create --body-file - <<'EOF'`. Never write temp files under `.git/` or `.claude/` (refused as sensitive).
- **Never rebase or force-push.** Sync with base by `git merge --no-edit origin/<base>` and a plain `git push` (`deliver` and `check-pr` say where).
- **A denied tool call is a hard stop.** A denial is the human's (or the guard's) no: name the exact command or path in the report. Never retry it another way or skip the step it served.

## Tracker

`bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh <REPO> <KEY>` prints `jira`, `linear`, `github` or `sous` (env `SDLC_TRACKER`, then a `<KEY>` that `sous show` finds in a local, not Jira-mirrored, Sous project, then `tracker` in the repo’s `.claude/sdlc.json`, then an `Issue tracker:` line in its `AGENTS.md` or `CLAUDE.md`, default `jira`; create mode has no key yet). Sous tasks of Jira-mirrored projects are Jira tickets. **Sous** calls use the Sous MCP (`mcp__sous__*`); local Sous tasks take no comments, so anything a skill would comment goes in `update_task` `append_notes`. Resolve it once in phase 0; every ticket call below uses that tracker's branch.

## Constants

| Name | Value |
|------|-------|
| `ATLASSIAN_CLOUD_ID` | resolved in phase 0 (step 2) |
| `MAX_REVIEW_ROUNDS` | `3` |
| `MAX_FIX_ATTEMPTS` | `2` |

## Autonomous mode

After the gate, every sibling skill applies the answers under its `## Unattended` heading instead of asking: tell each one it runs inside an unattended run past its gate. No AskUserQuestion, no ExitPlanMode. Permission prompts are not gates: they still go to the human. `MAX_FIX_ATTEMPTS` (`deliver`'s red local-check restarts) and `MAX_REVIEW_ROUNDS` here bound the siblings' retries; CI fixes follow `check-pr`'s own three-tier ladder, whose failure signatures carry across rounds.

### Unattended runs

A run is unattended once it is past its gate in any of these forms:
- `/sdlc` after its phase 1 gate.
- A factory run: `/tmp/sdlc-guard/<KEY>.unattended` exists.
- `/stc-mode` after its gate: `/tmp/sdlc-guard/stc-mode-<slug>.run` exists.

Inside one, every sibling skill applies its `## Unattended` section and asks nothing. When the run has no ticket key (a ticketless stc-mode chain), skip a sibling's `stage.sh <stage> <KEY>` calls and treat its `patch-id.sh … check <KEY>` as `changed`.

**Stages** (for the factory dashboard and the Sous route map): run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh <stage> <KEY>` on entering each one. It always writes the run state to `${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/runs/<run_id>.json`, and in a factory run also records the stage for the dashboard.

| Stage | When |
|-------|------|
| `preflight` | phase 0 starts |
| `implementing` | phase 2 starts |
| `pr-open` | right after `gh pr create` (`deliver` 6) |
| `ci` | before each `ci.sh wait` (`check-pr` 3 and 8) |
| `at-the-pass` | factory run, phase 3.5 |
| `fixing-review` | before `pr-feedback` runs (`check-pr` 7) |
| `done` | phase 5 report, before printing it |
| `failed` | a hard stop, before its report |
| `stopped` | the user cancels (phase 1) |

## Resume and pause

Plain `/sdlc <KEY>` only; factory mode resumes its own runs (`/sdlc resume`).

**Resume.** Before phase 0, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/resume.sh <KEY> <REPO>`. Exit 1 → no saved run, start normally. Otherwise show its output, pick the row below, and check what that row needs still exists:

| Last `stage` | Needs | Resume at |
|-------|-------|-----------|
| `preflight`, `stopped` | — | phase 1 (the gate was never passed) |
| `implementing` | `worktree` | phase 2; `implement --worktree` reuses the worktree and its uncommitted work |
| `pr-open`, `ci`, `at-the-pass`, `fixing-review` | `pr` | phase 4 with that PR, `WT` = `worktree` |
| `failed` | — | read its `note`, then the furthest row whose need exists: `pr` → phase 4, `worktree` → phase 2, else phase 1 |
| `done` | — | nothing to resume: print the PR |

Ask once (AskUserQuestion: "<KEY> stopped at <stage>. Resume at <phase>?" resume / restart / cancel); when a need is missing, name it in the question and drop the resume option. Resume → phase 0, then the phase from the table; the approval given in the earlier run stands, so skip phase 1. Restart → a normal start (`implement --worktree` reuses any worktree and branch that exist).

`pr: unknown …` means gh could not answer, so a PR may exist; never go on to a phase that can create one (2, 3) on that. Attended: say gh is unavailable (suggest `gh auth login`) and ask (AskUserQuestion: "Can't tell whether <KEY> has a PR." retry after auth / continue and create a PR / stop). Unattended: `stage.sh <stage> <KEY> --note "stopped: PR state unknown (gh unavailable); next: gh auth login, then /sdlc <KEY>"` and stop.

**Pause.** When the user says pause or stop, or the session has to end mid-run: run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh <current stage> <KEY> --note "done: <…>; next: <…>; open: <questions or none>"`, print the note, and end the turn. Not a hard stop: no `failed`, no handoff. `/sdlc <KEY>` picks it up; the next stage call clears the note.

## Hard stops

Stop, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh failed <KEY>`, run phase 5 step 0 (denials into the report), send a `PushNotification` naming the blocker (when that tool exists in the session), and print the phase 5 report so far (including the `SDLC-HANDOFF` line) with the blocker as the first `Needs you` line and in `blockers`. The report is the run's last message: factory mode stores only that, so a stop without a report is invisible. Never guess past these:
- Any phase 0 check fails
- A guard hook denial, or any other denied tool call (see Command rules)
- Repo named in the ticket's Pointers is a different repo from this one. Compare IDs, not names, so renames pass: `gh api repos/<pointer repo> --jq .node_id` ≠ `gh api repos/<org/name of REPO> --jq .node_id` (`git -C <REPO> remote get-url origin` gives the name)
- Baseline suite red (`implement` 7)
- An AC with no possible automated test (`implement` 8's testless block)
- Ticket ambiguous or contradicted by the code
- Factory run on a ticket labelled `ready-for-human` (phase 1)
- Merge conflict with base (`deliver` 2, `check-pr` autonomous sync)
- Local checks still red after `MAX_FIX_ATTEMPTS`
- Proof still failing after its fix round (`implement` 9.6, `deliver` 4c): the findings and evidence dir go under `Needs you`

## Phases

### 0. Preflight

Run every check before any gate, so the run can't fail late on tooling. First `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh preflight <KEY>` (create mode: once the key exists).

1. `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/preflight.sh <REPO> <KEY>` — one call; it checks the repo, `gh`/`acli` auth, warns on `defaultMode: plan` (harmless once the session has left plan mode), and lists the repo's own Bash `deny`/`ask` rules. Non-zero exit → stop and print its output verbatim; every `FAIL` line carries its fix.
2. Tracker MCP auth. MCP tools may be deferred: load with ToolSearch before calling them missing.
   - **Jira:** `getAccessibleAtlassianResources` lists the sites: `ATLASSIAN_CLOUD_ID` is the `id` of the one whose `url` matches the `Site:` of `acli jira auth status` (only one site → that one), and `JIRA_SITE` is its `url`. Fails → `/mcp` → re-auth Atlassian.
   - **Linear:** `mcp__linear-server__whoami` returns a user. Fails → `/mcp` → re-auth Linear.
   - **GitHub:** nothing more; `preflight.sh` already checked `gh` auth.
   - **Sous:** `mcp__sous__list_projects` succeeds. Fails → `/mcp` → reconnect sous.

### 1. Plan — `create-ticket`

Above any preview's reply line, add: `Approving starts the autonomous run: implement → PR → CI + review fixes.` Its "yes" is the approval for the whole run. On "cancel", run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh stopped <KEY>` and stop.

- **Create mode** (description): apply `create-ticket` in create mode, unchanged. Capture the new key.
- **Check mode** (key): load the ticket with `acli jira workitem view <KEY> --fields summary,description,labels --json | jq -r -f ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/adf.jq` (Linear: `get_issue`; GitHub: `bash ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/gh-issue.sh <KEY>`; Sous: `mcp__sous__get_task`, its `notes` are the description) and run `create-ticket`'s **Readiness** (pre-checks, classify, label) and quality gate on its description. `ready-for-human` → ask (AskUserQuestion: "<KEY> is ready-for-human: <reason>." run it anyway / stop); run it anyway relabels it `ready-for-agent`, stop runs `stage.sh stopped <KEY>`. Passes → phase 2, no gate. Fails → apply `create-ticket` update mode with the "restructure to template" target, keeping existing content; its preview is the gate.
- **Factory run** (the factory worker prompt says so): the factory's gate phase already approved this ticket, and that approval is also the permission for any `Verified by: manual` AC it contains. Load it and go to phase 2; never run the quality gate or show a preview. A ticket labelled `ready-for-human` (relabelled since it was queued) is a hard stop: blocker `<KEY> is ready-for-human: <reason from Open questions>`, fix `decide it, relabel ready-for-agent, then /sdlc retry <KEY>`.

### 2. Implement — `implement --worktree`

`bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh implementing <KEY>`. Check the repo-mismatch hard stop, then apply `implement` with `<KEY> --worktree <REPO>`. Capture its worktree path `WT` and base. `implement` proves the change black-box (its step 9.6, `prove-it` unattended) before committing; in a factory run each cook's prover picks its own free ports, so sibling worktrees don't collide. In a factory run, when the ticket's Pointers list a file under `.github/workflows/`, `touch /tmp/sdlc-guard/<KEY>.allow-workflows` (the approved ticket is the permission).

### 3. Deliver — `deliver`

Apply `deliver` with `WT` and that base. Capture the PR URL and `check-pr`'s result as round 1.

### 3.5. The pass (factory run only)

Plain `/sdlc` skips this. In a factory run, once phase 3 has a PR:

1. `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh at-the-pass <KEY>`.
2. End your turn with exactly one line and nothing else (`base` = the PR's base branch):
   ```
   AT-THE-PASS: {"key":"<KEY>","pr":"<url>","wt":"<WT>","base":"<base>"}
   ```
   The chef has the expediter (`expo`) check the PR against the ticket with a fresh read, then resumes you.

**Resume** (the chef's message): run `pr-feedback <url>` once. In a factory run it takes the expediter's findings as items next to any open PR feedback, verifies each like any other, and applies or skips it. Then phase 4. Record the expediter's items in the handoff's `expo` block and in `findings`.

### 4. Review loop

Until a round pushes nothing (`check-pr` step 6 not `success` and `pr-feedback` `pushed` = `no`) or `MAX_REVIEW_ROUNDS` rounds have run: invoke `/check-pr <url>` again. Bots re-review new commits, so each push can surface new feedback. Record each round's CI result and applied/skipped items.

Before phase 5, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh feedback <repo> <pr>` once more: bots such as `unblocked[bot]` can comment after CI goes green. Non-zero with rounds left → another round; with none left → a `Needs you` line.

### 5. Report

0. Factory run: Read `/tmp/sdlc-guard/<KEY>.denied` (missing file = no denials); each line goes under `Needs you`. Leave the markers: `run.sh finish` reads and removes them.
`bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh done <KEY>`, then:

0.5. Plain `/sdlc` with CI `pass` and nothing under `Needs you` (the factory's `finish` does this for its runs): forget the run's state, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh clear <KEY>` and `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh sig-clear <repo> <pr>`. Otherwise keep it for a resumed run.

1. Move the ticket to **In Review**. Bookkeeping, never a blocker: record `moved` (did the move succeed) and the resulting `status` for the handoff's `ticket`. None matches → `moved: false`, note it in the report.
   - **Jira:** `getTransitionsForJiraIssue`, then apply (`transitionJiraIssue`, by transition **id**) the one whose target status name contains "Review" (e.g. transition "Ready for Review" → status "Peer Review"). Match on the target status, never on the transition name.
   - **Linear:** `list_issue_statuses` (`team`: the issue's team), pick the status whose name contains "Review", apply with `save_issue` (`id: <KEY>`, `state: <status id>`).
   - **GitHub:** no status to move: the open PR's `Closes #<n>` is the link. `moved: true` when the PR body has that line; report the status as `In Review (PR open)`.
   - **Sous:** from `mcp__sous__list_projects`, the first lane, in the task's project's lane order, whose name contains "Review"; apply with `mcp__sous__update_task` (`id: <KEY>`, `status: <lane name>`). No such lane → leave the status, `moved: false`.
2. Print the report and, when the tool exists, send a short `PushNotification` (done + PR URL):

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

Ticket URL: Jira `<JIRA_SITE>/browse/<KEY>`; Linear the issue's `url` (`get_issue`); GitHub `https://github.com/<owner/repo>/issues/<n>`; Sous has no URL: print `<KEY> (Sous)`. Omit `Needs you` when empty.

3. The report's last line is the machine-readable handoff, one line of compact JSON (factory mode parses it; `ready` needs `pr`, `ci: "pass"`, no `blockers`, `needs_human: 0`, and its own check that the PR is open, not a draft, with no failing or pending checks; `ticket.moved: false` is only a warning):

```
SDLC-HANDOFF: {"key":"<KEY>","pr":"<url or empty>","diffstat":"<git diff --shortstat origin/<base>...HEAD>","ci":"pass|fail|none","ticket":{"moved":true,"status":"<status or null>"},"review":{"rounds":0,"applied":0,"skipped":0,"needs_human":0},"expo":{"findings":0,"applied":0,"skipped":0},"findings":[{"item":"<file:line — one line>","result":"applied|skipped|needs-human"}],"verify":["<manual T# or step to check by hand>"],"blockers":[{"blocker":"<exact blocker>","fix":"<exact fix>"}]}
```
