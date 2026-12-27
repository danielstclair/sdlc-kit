---
name: sdlc
description: "The one front door: take a ticket, a description or an @file from ticket to reviewed PR with one approval gate, the ticket preview (plus the few questions listed under Hard stops). Then implement in a worktree, deliver, and fix CI and review feedback unattended. Typed with several tickets, runs them in parallel (factory mode); typed `chain <task>`, chains skills for one task; only research, a spike, or work the user says needs no ticket or no PR goes to agent-team. Local markdown, Jira, Linear, GitHub or Sous."
argument-hint: "[KEY | @ticket.md | EPIC-KEY | \"what to build\"] | [--away] [MAX=n] KEY[@/repo/path]... | on [MAX=n] [/repo/path...] | off [now] | merge on|off | decide on|off | triage on|off [/repo/path] | unwatch [/repo/path] | pick [n|KEY...|follow-ups] | tell KEY|chef \"text\" | release KEY | chain <task> | status | retry KEY | cancel KEY | clear | resume | away off"
when_to_use:
  - /sdlc
  - ticket to PR
  - end to end ticket
  - run the full sdlc
  - tell the factory
  - tell GH-123 to review and release
  - answer the factory run
---

# SDLC — Ticket to Reviewed PR

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

## Dispatch

`/sdlc` is the one front door. Factory mode and chain mode start only from a command the user typed, never from your own reading of a request. First row that matches wins:

| How you got here | Arguments | Do |
|---|---|---|
| The user's own message is `/sdlc` or `/sdlc-kit:sdlc` | exactly `status`, `clear`, `resume`, `away off`, `retry <KEY>`, `cancel <KEY>`, `release <KEY>`, `on` (plus optional `MAX=n` and repo paths), `off`, `off now`, `merge on`, `merge off`, `decide on`, `decide off`, or `triage on`, `triage off` or `unwatch` (plus an optional path) | Read [`factory.md`](factory.md), follow it, stop reading here |
| The user's own message is `/sdlc` or `/sdlc-kit:sdlc` | `pick`, plus an optional number, ticket keys or repo paths, or `follow-ups` | Read [`pick.md`](pick.md), follow it, stop reading here |
| The user's own message, typed as `/sdlc tell …` or in plain words ("tell GH-136 to …", "ask the factory …") | a message for a factory run or for the factory itself (`chef`) | Read [`factory.md`](factory.md), follow its `tell` argument, stop reading here. It starts nothing, so it needs no typed command |
| The factory session's loop, or the user's own message | exactly `tick` | Read [`factory.md`](factory.md), follow its **Tick**, stop reading here. It does nothing while the factory is off |
| The user's own message is `/sdlc` or `/sdlc-kit:sdlc` | only items (bare keys, `KEY@/abs/path`, separately quoted descriptions) plus optional `--away` / `MAX=n`, and: two or more items, or one `KEY@/abs/path`, or `--away` or `MAX=n` given | same |
| same | exactly one bare Jira key whose issue type is `Epic` | **Epic** below |
| The user's own message is `/sdlc chain <task>` or `/sdlc-kit:sdlc chain <task>` | the task in plain words | Read [`chain.md`](chain.md) with the task, follow it, stop reading here |
| A factory worker prompt (`Factory run. Cook <KEY> in repo <dir>.`) | — | Single-ticket run, as a factory run |
| Any other way (the model picked this skill), and the request names several tickets | — | Print `Several tickets run in parallel only when you type it: /sdlc <KEY> <KEY>…` and stop. Never read `factory.md` |
| Any way, and the request is exploratory or ticketless: only research, a spike, or work the user says needs no ticket or no PR (a plain feature description is not: it goes to create mode) | — | Hand it to `agent-team` with the task (`--away` when the user said they will be away): it has no ticket gate, a tester and a verifier. Stop |
| Any other way, and the request is to chain skills or "skip the chatter" | — | Print `Chaining skills runs only when you type it: /sdlc chain <task>` and stop. Never read `chain.md` |
| Anything else | — | Single-ticket run |

**Epic:** check the type with `acli jira workitem view <KEY> --fields issuetype --json | jq -r .fields.issuetype.name`. List its open children with `acli jira workitem search --jql "parent = <KEY> AND statusCategory != Done" --fields key,summary,status --json --paginate`, then ask (AskUserQuestion: "<KEY> is an epic with N open tickets: <keys>. Run them in parallel in factory mode?"; options `Factory mode (Recommended)`, `Factory mode, away`, `Just the epic`, `Stop`). Factory mode → Read [`factory.md`](factory.md) with the child keys as items (plus `--away` for the away option); this answer is the user's command. `Just the epic`, or no open children (say so) → the single-ticket run.

## Single-ticket run

**Arguments:** `$ARGUMENTS` — either:
- a ticket key (`[A-Z]+-\d+`, Jira, Linear or Sous; `LOCAL-<n>` for a file ticket; a GitHub issue as `GH-<n>`, `#<n>` or its URL, normalized to `GH-<n>`) → **Resume** check, then phase 1 in check mode with that key, or
- `@<path>.md`, or a bare `<path>.md` that exists as a file → import it: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <REPO> new <path>` prints the new `LOCAL-<n>` key (the script needs no tooling), then handle that key as in the line above, minus the **Resume** check (a key just created has no saved run): phase 0, then phase 1 in check mode (it is a file ticket whatever the repo's tracker, even under `SDLC_TRACKER`). An `@path` that is not a file → say so and stop, or
- anything else (or nothing) → phase 1 in create mode with it as the starting description.

Runs against one repo, `REPO` (absolute path): the dir a factory worker's prompt names, else `git rev-parse --show-toplevel`. **One human gate:** the `create-ticket` preview (create mode, or a key whose ticket fails the quality gate). Everything after it is autonomous (see **Autonomous mode**). Stop only on a hard stop.

## Guard (factory runs)

`${CLAUDE_PLUGIN_ROOT}/skills/sdlc/guard.sh` is the factory `PreToolUse` hook on both clients. It is armed by any of: `/tmp/sdlc-guard/<KEY>.unattended` and `factory-<KEY>.run` (both written by factory mode's `run.sh claim`), `stc-mode-<slug>.run` (stc-mode), or `team-<slug>.away` (agent-team away mode). Each check below is a named guard the user can switch with [`guards`](../guards/SKILL.md); all of them are on by default, and in away mode the [`relaxed` profile](../guards/SKILL.md#away-factory-runs-relaxed-or-strict) (the default) loosens `rebase`, `files` and `rules`. While armed it denies `gh pr merge` and merges via the API, rebases, force/mirror pushes, pushes to `main`/`master`/`dev`, edits to `.env*` and staging one, edits under `.github/workflows/` unless allowed, `run.sh send` and `run.sh release <KEY> --now` (a run never speaks as the user). It also applies the target repo's `.claude/settings.json` Bash `deny`/`ask` rules. It finds `<KEY>` from the branch of the directory the call acts on (`git -C`, `--prefix`, shell working directory, or the edited file); when that branch names no armed key, a `factory-<KEY>.run` marker covers every checkout of the run's repo in the session that claimed it, so `gh … --repo` calls from the parent's checkout are checked too. `factory-<KEY>.run`, `stc-mode-<slug>.run` and `team-<slug>.away` hold the arming Claude Code session's id and leave other sessions alone; a marker or call without an id (Codex, Antigravity) covers every session. Runs of the switched-on factory are also held to the user's asks, whatever the switches say (`sdlc/hold.sh`). Every denial, except one that says it is not a hard stop, is appended to `/tmp/sdlc-guard/<KEY>.denied`.

## Command rules

Each rule keeps permission prompts few and readable for the human who answers them, and makes failures loud.
- **Sibling skills:** load with the Skill tool in Claude Code (`sdlc-kit:<name>`) or read the bundled `SKILL.md` in Codex.
- **One command per Bash call.** No `;`/`&&`/`||` chains, `$(...)`, backticks, shell functions, loops, or `VAR=` assignments; anything that needs them lives in a plugin script (`bash ${CLAUDE_PLUGIN_ROOT}/skills/<skill>/<script>.sh …`). Pipes only into `jq`/`grep`/`head`. Run an inner command first and paste its output literally.
- **Never rely on `cd`.** A subagent's cwd resets between calls. Use `git -C <dir>`, the build tool's dir flag (`npm --prefix <dir>`, `make -C <dir>`, …), `gh … --repo <org/name>` and absolute paths.
- **Files:** read and search with Read/Glob/Grep, not `ls`/`cat`/`find` on paths. Never write inline `python3 -c`/`node -e` scripts: if a skill lacks a script for a job, stop and name the gap.
- **Message bodies via stdin:** `git commit -F - <<'EOF'` and `gh pr create --body-file - <<'EOF'`. Never write temp files under `.git/` or `.claude/` (refused as sensitive).
- **Never rebase or force-push.** Sync with base by `git merge --no-edit origin/<base>` and a plain `git push` (`deliver` and `check-pr` say where).
- **A denied tool call is a hard stop.** A denial is the human's (or the guard's) no: name the exact command or path in the report. Never retry it another way or skip the step it served. The one exception is a denial that says it is not a hard stop: do what it says, once.

## Asks

The user's asks are state, not conversation: a long run or a compaction must not drop or paraphrase them. They live in a ledger, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/asks.sh` (`--ledger sdlc-<KEY>` in a run; usage in its header). Every sdlc-kit skill follows this:
- **Record** each instruction, constraint, prohibition, preference or approval the moment the user gives it: `asks.sh add <<'EOF'` with JSON holding the words verbatim, `kind`, the `actions` and `targets` it covers, and each condition it states in `conditions`. Only an ask that names an action in `actions` gates it, through its conditions (an approval without conditions never blocks; a prohibition always does); leave `actions` empty for anything that is not a rule about merge, push, release, publish or destroy. Empty `targets` means the ask's own repo, and so does `*` unless recorded outside any repo (then every repo). The ask's repo is the one `--dir` (default cwd) sits in: record an ask about another repo with `--dir <that repo>` or explicit `owner/repo` targets. For an AskUserQuestion answer, `source` is the question and `words` the picked option's full label and description. An approval carries every condition its question stated: "merge each once its review is fixed and CI is green" is two conditions.
- **Meet** a condition only with evidence for that target at its current head: `asks.sh meet <id> <n> <owner/repo#N> --sha <head> --evidence "<what proved it>"`. A new push makes it unmet again.
- **Allow** what a prohibition leaves to the user ("never push unless I ask") when they ask for it: `asks.sh allow <id> <action> <target> --sha <head> --evidence "<their words>"`. It covers that action on that target only; a flat prohibition is refused.
- **Except the factory** when the user lets factory runs do what a prohibition forbids: `asks.sh except-factory <id> --evidence "<their words>"`. It covers runs of the switched-on factory only, through `asks.sh check … --factory <KEY>`: pushing the run's own branch, and merging its own PR into the default branch by `run.sh merge`, once the local checks and a review by the factory passed at that commit. Everywhere else the prohibition stands.
- **Before a gate action** (merge, release, publish, delete, or a push to a shared or base branch the user did not ask for in this turn): `asks.sh check <action> <target> --sha <head>`. Exit 1 → stop and name each unmet condition. A push the user asks for while attended is approved by that ask: record it and push. `agent-team --away` pushes are blocked by its guard (`agent-team/away.sh`); other unattended runs run the check before any push to a shared or base branch. Never decide a condition no longer matters, and never offer to skip a required review. Unless the user has switched them off ([`guards`](../guards/SKILL.md), on by default), the `asks` and `review` guards make the `merge-gate.sh` hook deny merges with unmet conditions, or into the default or a protected branch without a review of the current head, in every session. This check is yours to run either way.
- **Resume, compaction, pause:** run `asks.sh open` and print it before going on. A decision the user declined to make stays open: ask again, never fill it in yourself.
- **Close** with `asks.sh satisfy <id> --evidence …`, or `withdraw` when the user takes it back (their words as evidence). Approvals of only a merge or push whose targets are all merged or closed PRs close by themselves: `asks.sh settle` runs in the background at a resume or compaction, and in `release`. Never settle anything else by judgment.

## Tracker

`bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh <REPO> <KEY>` prints `file`, `jira`, `linear`, `github` or `sous` (a `LOCAL-<n>` `<KEY>` with a file in `<REPO>/.sdlc/tickets`, then env `SDLC_TRACKER`, then a `<KEY>` that `sous show` finds in a local, not Jira-mirrored, Sous project, then `tracker` in the repo’s `.sdlc/config.json` or `.claude/sdlc.json`, then an `Issue tracker:` line in its `AGENTS.md` or `CLAUDE.md`, then `tracker` in the user config, then `jira` when `acli jira auth status` succeeds, else `file`; create mode has no key yet). `preflight.sh` prints which one it picked and why (`tracker: <value> (<source>)`). Sous tasks of Jira-mirrored projects are Jira tickets. **File** tickets are `<REPO>/.sdlc/tickets/LOCAL-<n>.md`, handled only by `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <REPO> new|show|status`; they need no account, CLI or MCP. Their status values are `todo`, `in-progress`, `in-review`, `done`. `LOCAL-<n>` numbers are unique per machine (a counter in `${SDLC_KIT_HOME:-~/.claude/sdlc-kit}/local-seq`), so run state, asks ledgers and factory queues keyed by ticket never collide across repos. A file ticket key given with no ticket file falls through to the other tracker rules. When preflight finds no configured or signed-in tracker (`tracker: file (default)`) for a key that is not `LOCAL-<n>`, it fails and names `! acli jira auth login` and the config that would fix it. **Sous** calls use the Sous MCP (`mcp__sous__*`); local Sous tasks take no comments, so anything a skill would comment goes in `update_task` `append_notes`. Resolve it once in phase 0; every ticket call below uses that tracker's branch.

## Constants

| Name | Value |
|------|-------|
| `ATLASSIAN_CLOUD_ID` | resolved in phase 0 (step 2) |
| `MAX_REVIEW_ROUNDS` | `3` |
| `MAX_FIX_ATTEMPTS` | `2` |

## Autonomous mode

After the gate every sibling skill applies its `## Unattended` section instead of asking, and `stage.sh <stage> <KEY>` records each stage. Read [`autonomous.md`](autonomous.md) for the rules, the unattended-run definition and the stage list. `MAX_FIX_ATTEMPTS` and `MAX_REVIEW_ROUNDS` bound the siblings' retries.

## Resume and pause

Plain `/sdlc <KEY>` only; factory mode resumes its own runs (`/sdlc resume`).

**Resume.** Before phase 0, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/resume.sh <KEY> <REPO>` and `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/asks.sh open --dir <REPO>`; print the open asks. Exit 1 → no saved run, start normally. Otherwise show its output, pick the row below, and check what that row needs still exists:

| Last `stage` | Needs | Resume at |
|-------|-------|-----------|
| `preflight`, `stopped` | — | phase 1 (the gate was never passed) |
| `implementing` | `worktree` | phase 2; `implement --worktree` reuses the worktree and its uncommitted work |
| `pr-open`, `ci`, `at-the-pass`, `fixing-review` | `pr` | phase 4 with that PR, `WT` = `worktree` |
| `failed` | — | read its `note`, then the furthest row whose need exists: `pr` → phase 4, `worktree` → phase 2, else phase 1 |
| `done` | — | nothing to resume: print the PR |

Ask once (AskUserQuestion: "<KEY> stopped at <stage>. Resume at <phase>?" resume / restart / cancel); when a need is missing, name it in the question and drop the resume option. Resume → phase 0, then the phase from the table; the approval given in the earlier run stands, so skip phase 1. Restart → a normal start (`implement --worktree` reuses any worktree and branch that exist).

`pr: unknown (no GitHub origin in REPO)` → `REPO` has no GitHub `origin`: say so and stop. `pr: unknown (gh unavailable)` means gh could not answer, so a PR may exist; never go on to a phase that can create one (2, 3) on that. Attended: say gh is unavailable (suggest `gh auth login`) and ask (AskUserQuestion: "Can't tell whether <KEY> has a PR." retry after auth / continue and create a PR / stop). Unattended: `stage.sh <stage> <KEY> --note "stopped: PR state unknown (gh unavailable); next: gh auth login, then /sdlc <KEY>"` and stop.

**Pause.** When the user says pause or stop, or the session has to end mid-run: run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh <current stage> <KEY> --note "done: <…>; next: <…>; open: <questions or none>"`, print the note, and end the turn. Not a hard stop: no `failed`, no handoff. `/sdlc <KEY>` picks it up; the next stage call clears the note.

## Hard stops

Stop, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh failed <KEY>`, run phase 5 step 1 of [`report.md`](report.md) (denials into the report), send a `PushNotification` naming the blocker (when that tool exists in the session), and print the phase 5 report so far (including the `SDLC-HANDOFF` line) with the blocker as the first `Needs you` line and in `blockers`. The report is the run's last message: factory mode stores only that, so a stop without a report is invisible. Never guess past these:
- Any phase 0 check fails
- A guard hook denial, or any other denied tool call (see Command rules)
- Repo named in the ticket's Pointers is a different repo from this one. Compare IDs, not names, so renames pass: `gh api repos/<pointer repo> --jq .node_id` ≠ `gh api repos/<org/name of REPO> --jq .node_id` (`git -C <REPO> remote get-url origin` gives the name)
- Baseline suite red (`implement` 7)
- An AC with no possible automated test (`implement` 8's testless block)
- Ticket ambiguous or contradicted by the code
- Factory run on a ticket labelled `ready-for-human` (phase 1)
- Merge conflict with base where both changes can't stand (`deliver` 2, `check-pr` autonomous sync)
- Local checks still red after `MAX_FIX_ATTEMPTS`
- Proof still failing after its fix round (`implement` 9.6, `deliver` 4c): the findings and evidence dir go under `Needs you`
- `asks.sh check` exits 1 before a gate action, or the merge gate denies: the unmet conditions go under `Needs you`

## Phases

### 0. Preflight

Run every check before any gate, so the run can't fail late on tooling. First `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh preflight <KEY>` (create mode: once the key exists).

1. `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/preflight.sh <REPO> <KEY>` — one call; it checks the repo, `gh` auth, the tracker (`acli` only when the tracker is Jira, `sous` only for Sous), the shape of each sdlc config file (`config.sh files`), warns on `defaultMode: plan` (harmless once the session has left plan mode), and lists the repo's own Bash `deny`/`ask` rules. Non-zero exit → stop and print its output verbatim; every `FAIL` line carries its fix.
2. Tracker MCP auth. MCP tools may be deferred: load with ToolSearch before calling them missing.
   - **Jira:** `getAccessibleAtlassianResources` lists the sites: `ATLASSIAN_CLOUD_ID` is the `id` of the one whose `url` matches the `Site:` of `acli jira auth status` (only one site → that one), and `JIRA_SITE` is its `url`. Fails → `/mcp` → re-auth Atlassian.
   - **Linear:** `mcp__linear-server__whoami` returns a user. Fails → `/mcp` → re-auth Linear.
   - **GitHub:** nothing more; `preflight.sh` already checked `gh` auth.
   - **File:** nothing more; no account, CLI or MCP is involved.
   - **Sous:** `mcp__sous__list_projects` succeeds. Fails → `/mcp` → reconnect sous.

### 1. Plan — `create-ticket`

Above any preview's reply line, add: `Approving starts the autonomous run: implement → PR → CI + review fixes.` Its "yes" is the approval for the whole run; record it (`asks.sh add --ledger sdlc-<KEY>`, kind `approval`, with any conditions the user added). On "cancel", run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh stopped <KEY>` and stop.

- **Create mode** (description): apply `create-ticket` in create mode, unchanged. Its preview always shows here, even when the user asked to create: it is the run's gate, not a creation gate (`create-ticket` **Approval**). Capture the new key.
- **Check mode** (key): load the ticket with `acli jira workitem view <KEY> --fields summary,description,labels --json | jq -r -f ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/adf.jq` (Linear: `get_issue`; GitHub: `bash ${CLAUDE_PLUGIN_ROOT}/skills/fetch-ticket/gh-issue.sh <KEY>`; Sous: `mcp__sous__get_task`, its `notes` are the description; file: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <REPO> show <KEY>`, minus its frontmatter) and run `create-ticket`'s **Readiness** (pre-checks, classify, label) and quality gate on its description. `ready-for-human` → ask (AskUserQuestion: "<KEY> is ready-for-human: <reason>." run it anyway / stop); run it anyway relabels it `ready-for-agent`, stop runs `stage.sh stopped <KEY>`. Passes → phase 2, no gate. Fails → apply `create-ticket` update mode with the "restructure to template" target, keeping existing content; its preview is the gate.
- **Factory run** (the factory worker prompt says so): the factory's gate phase, or the `factory-ready` label the user put on it, already approved this ticket, and that approval is also the permission for any `Verified by: manual` AC it contains. Load it and go to phase 2; never run the quality gate or show a preview. A ticket labelled `ready-for-human` (relabelled since it was queued) is a hard stop: blocker `<KEY> is ready-for-human: <reason from Open questions>`, fix `decide it, relabel ready-for-agent, then /sdlc retry <KEY>`.

### 2. Implement — `implement --worktree`

`bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh implementing <KEY>`. Check the repo-mismatch hard stop, then apply `implement` with `<KEY> --worktree <REPO>`. Capture its worktree path `WT` and base. `implement` proves the change black-box (its step 9.6, `prove-it` unattended) before committing; in a factory run each cook's prover picks its own free ports, so sibling worktrees don't collide. In a factory run, when the ticket's Pointers list a file under `.github/workflows/`, `touch /tmp/sdlc-guard/<KEY>.allow-workflows` (the approved ticket is the permission).

### 3. Deliver — `deliver`

Apply `deliver` with `WT` and that base. Capture the PR URL and `check-pr`'s result as round 1.

### 3.5. The pass (factory run only)

Plain `/sdlc` skips this. In a factory run, once phase 3 has a PR, Read [`pass.md`](pass.md) and follow it, then go on to phase 4.

### 4. Review loop

Until a round pushes nothing (`check-pr` step 6 not `success` and `pr-feedback` `pushed` = `no`) or `MAX_REVIEW_ROUNDS` rounds have run: invoke `/check-pr <url>` again. Bots re-review new commits, so each push can surface new feedback. Record each round's CI result and applied/skipped items.

Before phase 5, run `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh feedback <repo> <pr>` once more: bots such as `unblocked[bot]` can comment after CI goes green. Non-zero with rounds left → another round; with none left → a `Needs you` line.

### 5. Report

Read [`report.md`](report.md) and follow it: denials into `Needs you`, `stage.sh done`, the ticket moved to In Review, the report, and its last line `SDLC-HANDOFF:`. A hard stop prints the same report.
