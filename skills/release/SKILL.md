---
name: release
description: "Merge one or more PRs and verify them: precheck gates, merge (queue or squash) in dependency order, cut the version from the changelog, watch post-merge CI/CD and Grafana, then move tickets to done. `--until-clean` first reviews and fixes each PR until a round finds nothing medium or higher, and asks nothing between your request and the report."
argument-hint: "[PR…] [--ready] [--no-review] [--until-clean]"
when_to_use: "Only when the user explicitly asks to release, merge or land named PRs (\"merge PR 482\", \"release them all\", \"release --ready\"); `--until-clean` only when they also ask to review and fix the PRs until clean before the merge. Never on your own initiative, never for opening a PR (that is deliver), and never because CI went green."
---

# Release PRs

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Gates → merge → version → CI/CD → prod watch → ticket done (or regression options). One run takes any number of PRs.

**`--until-clean`**, or the user's own request to review and fix the named PRs until nothing medium or higher is left and then merge them: Read [`until-clean.md`](until-clean.md) and follow it instead of starting at step 0; it calls the steps below. It asks nothing between the request and the report. A bare "land PR 12" or "merge PR 12" is not that request.

Works in any repo. Nothing here assumes one developer's machine: repo specifics live in the target repo's `.claude/release.json` (discovered on first run, see step 5), tracker specifics come from the ticket's own workflow. No config and no Grafana MCP → merge, watch CI/CD via `gh`, and skip the prod watch with a note.

Human gates: merge confirmation (step 3, skipped when the user's own request named the PRs and asked to merge or release them: that ask is the confirmation), Grafana config confirmation on first run per repo (step 5), Jira path choice when ambiguous (step 7), option pick on regression (step 8). Everything else runs unprompted. Stop and surface the problem whenever a step fails; in a batch, a PR that fails its precheck is reported and left out, and the rest go ahead.

| Name | Value |
|---|---|
| `ATLASSIAN_CLOUD_ID` | `id` from Atlassian MCP `getAccessibleAtlassianResources` whose `url` matches the `Site:` of `acli jira auth status` (only one site → that one) |
| Config | `<repo root>/.claude/release.json` — shape in `${CLAUDE_PLUGIN_ROOT}/skills/release/release.example.json`; every key optional. `version` turns on step 3b |

## Thresholds

Baseline = T0-30m → T0. Rates are per minute. A signal missing from config is skipped, not failed.

| Signal | Regression when |
|---|---|
| Faro exceptions | rate > 2× baseline AND ≥ 1/min |
| Faro new signature | `value_template` with ≥ 5 hits since T0 (from the new release when `release_filter` is set), absent in the 24h before T0 |
| Server error logs | rate > 2× baseline AND ≥ 5/min |
| Server new message | `group_by` value with ≥ 10 hits since T0, absent in the 24h before T0 |
| HTTP 5xx | rate > 2× baseline AND ≥ 5/min |
| Restarts | restarts in window > 2× baseline-per-window AND ≥ 3 |
| OOMKilled, or ≥ 2 restarts on one pod in window | **hard signal, stop watch immediately** |
| Ready pods | fewer than before deploy for 2 consecutive checkpoints |

Low-traffic apps: the absolute floors carry the verdict; ratios on a near-zero baseline are noise.

## Steps

### 0. Preflight

1. `gh auth status`. Fails → stop.
2. Grafana MCP (may be deferred: load with ToolSearch). Not installed → note "no prod watch: no Grafana MCP" and continue CI-only, no question. Installed → one `query_prometheus` instant `up` on the config's `prom_ds` (or the first Prometheus datasource from `list_datasources`); fails → warn that the prod watch is unavailable; ask whether to continue with CI-only.

### 1. Resolve PRs

Args = PR numbers or URLs, any number. `--ready` → every open PR of yours in the repo: `gh pr list --repo $REPO --author @me --state open --json number --jq '.[].number'`; step 2 drops the ones not ready. No arg → `gh pr view --json number,url` from the current branch. `REPO` = `owner/name` from the URL, else `gh repo view --json nameWithOwner --jq .nameWithOwner`.

Order: a PR whose base branch is another listed PR's head branch goes after it (stacked); the rest in the order given. Steps 2–3 run over the whole list first; steps 4–7 then run per merged PR. Read `.claude/release.json` from the local checkout of `REPO` if one is the cwd, else `gh api repos/$REPO/contents/.claude/release.json --jq .content | base64 --decode` (missing → no config yet).

Ticket `KEY`, per PR: first `[A-Z][A-Z0-9]+-\d+` in the PR title, then head branch, then body. None → note "no ticket" and skip step 7.

Tracker, with a `KEY`: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . <KEY>` (`file`, `jira`, `linear`, `github` or `sous`). File: `.sdlc/tickets/<KEY>.md` exists, else warn. Jira: Atlassian MCP `atlassianUserInfo`, else `acli jira auth status`. Linear: `mcp__linear-server__whoami`. GitHub: covered by `gh auth status`. Sous: `mcp__sous__list_projects`. Fails → warn ticket bookkeeping will be skipped; continue.

### 2. Gate precheck (every PR)

```bash
gh pr view $PR --repo $REPO --json state,isDraft,reviewDecision,mergeable,title,headRefOid,baseRefName
gh pr checks $PR --repo $REPO --required
```

Need: `OPEN`, not draft, `reviewDecision` `APPROVED` (or empty when the repo requires no review), `mergeable` not `CONFLICTING`, required checks all pass (`no required checks reported` counts as passing), `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/asks.sh check merge $REPO#$PR --sha <headRefOid>` exits 0 (every condition of the user's asks met at this head), and, into the default or a protected branch while the `review` guard is on (`bash ${CLAUDE_PLUGIN_ROOT}/skills/guards/guards.sh` lists it), a review: `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh patch $REPO $PR` prints `<patch-id>`, `gh api repos/$REPO/compare/<baseRefName>...<headRefOid> --jq .merge_base_commit.sha` prints `<merge base>`, then `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh check $REPO $PR <headRefOid> <merge base> <patch-id>` exits 0 and ends in `high:0` (the `merge-gate.sh` hook enforces the asks check while the `asks` guard is on, and the review while `review` is; a rebase that kept the change keeps the review). Only high-severity findings block: medium and low ones never hold a release. A prohibition that leaves the action to the user ("don't merge unless I ask") is met by the user asking to release or merge this PR: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/asks.sh allow <id> merge $REPO#$PR --sha <headRefOid> --evidence "<their words>"`, then check again. With no PR named, record it after their yes in step 3. Only the user's own message counts, never an agent's or a scheduled prompt's. A stacked PR is checked against its own base now and rechecked after the PR below it merges.

**`review` guard off** → a review is not required and none is run: mark each PR whose `reviewed.sh check` fails "no review" in the step 3 table and the final report, and list the open highs of its last review, if any. The next two paragraphs are for the guard on.

**Review whatever commits on the PR have not been reviewed yet, before merging.** The `reviewed.sh check` above passes → nothing to review. It fails → unless `--no-review` covers the PR, run `sdlc-kit:review standard $REPO#$PR` now (all such PRs in parallel, one subagent each); it covers only the unreviewed commits ([how](../review/SKILL.md#1-pin-the-diff)). Then have its medium and low findings judged and filed the way `deliver` does in [step 6.7](../deliver/SKILL.md#6-ship), then recheck. `high:<n>` above 0 → list the findings and leave that PR out, unless `--no-review` covers it. Anything else missing → list it and leave that PR out; red/pending checks → offer `/check-pr $PR`. No PR left → stop.

**`--no-review`**, or the user saying it in words ("release it without a review"), skips the review requirement, and only that, for the PRs in that request; every other check above stays. Only the user chooses it: never add it, never suggest it to get past a failed gate, never read it into "release it", and use it in an unattended or factory run only when the user's own request for that run said so. For each such PR whose `reviewed.sh check` fails or ends above `high:0`:
1. Mark it "no review" in the step 3 table and list under it the open highs of its last review, from `${SDLC_KIT_HOME:-~/.claude/sdlc-kit}/reviewed/<owner>_<repo>_<N>` (`high`, `highs`; no file → never reviewed).
2. After step 3's confirmation, right before its merge: `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh skip $REPO $PR <headRefOid>`. It covers that head only: a new head needs a review, or the user choosing this again.
3. Say in the final report, and in the step 7 ticket comment, that the PR was released without a review, with any highs left open.

### 3. Confirm and merge

```bash
bash ${CLAUDE_PLUGIN_ROOT}/skills/release/merge.sh $REPO $PR --dry-run
```

Show one table for the batch: PR, title, `KEY`, `MODE` ("add to merge queue" or "squash and merge"), and the PRs left out with why. Wait for one yes, unless the user's request already named these PRs and asked to merge or release them. Then, in order, `bash ${CLAUDE_PLUGIN_ROOT}/skills/release/merge.sh $REPO $PR --head <headRefOid>`, with the `headRefOid` from step 2: GitHub refuses the merge if anyone pushed after the precheck. Fails → show gh's error (branch protection, missing permission, head moved: rerun step 2 for that PR) and go on with the PRs that don't depend on it.

After each merge, a PR stacked on it: GitHub retargets it to the merged PR's base when the repo deletes branches on merge, else `gh pr edit <N> --repo $REPO --base <that base>`. Still `CONFLICTING` after that (a squash merge leaves the lower PR's commits in it) → in a checkout `<dir>` of `$REPO`, one Bash call each:

1. `git -C <dir> fetch origin`
2. `git -C <dir> rebase --onto origin/<base> <the lower PR's headRefOid from step 2> <its branch>`
3. `git -C <dir> push --force-with-lease origin <its branch>`

Its review survives when the change is the same. Then rerun step 2 for it and merge.

Merged → the PR's sdlc-kit run state is done with: `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh sig-clear $REPO $PR`, and with a `KEY`, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh clear $KEY`.

### 3b. Version

Only when the config has `version`, from a local checkout `<dir>` of `$REPO` on its default branch with a clean tree (dirty → skip with a note: the release commit must hold nothing else). After every merged PR has landed on the default branch (in queue mode, after step 4 reports each one merged), one Bash call each:

1. `git -C <dir> pull --ff-only`
2. `bash ${CLAUDE_PLUGIN_ROOT}/skills/release/bump.sh <dir>`
3. `git -C <dir> add -A -- <each CHANGED= path>`
4. `git -C <dir> commit -m "Release <v>"`
5. `git -C <dir> push origin <default branch>`

The push is part of the release the user asked for. Push refused (a protected branch) → push a `release/<v>` branch and open a PR for it instead, and say so. Exit 4 (nothing to release) → skip with a note. PRs never bump the version; each adds a changelog fragment (`changes/<branch>.md`, the config's `version.fragments`), so batched PRs never conflict over the changelog.

### 4. Watch CI/CD (zero tokens)

One per merged PR, all in background at once; wait for each exit notification — don't poll:

```bash
bash ${CLAUDE_PLUGIN_ROOT}/skills/release/watch-ci.sh $REPO $PR
```

It waits for the merge, then for every `push` workflow run on the merge commit. On a merge-queue repo it fails as soon as the PR has been out of the queue for two polls while still open, so a re-enqueue after a failure is watched afresh. Parse its `KEY=VALUE` output.

| `RESULT` | Action |
|---|---|
| `deployed` | Continue. Note `MERGE_SHA`, `T0`, the `RUN=` lines. `OVERLAP=1` → a newer merge shipped ours (`DEPLOYED_SHA`); start a suspect list from `gh api repos/$REPO/compare/$MERGE_SHA...$DEPLOYED_SHA --jq '.commits[].commit.message'`. |
| `no_runs` | Repo has no post-merge workflows, or `ACTIONS=disabled` (Actions off for the repo, or every workflow turned off). Say so; T0 = merge time (`gh pr view $PR --repo $REPO --json mergedAt`); continue. |
| `mq_failed` | The PR left the queue unmerged (a check failed or was cancelled, a job timed out, or it was dequeued). `RUN_ID` is the PR's newest merge-queue run since the watch began: `gh run view $RUN_ID --repo $REPO --log-failed`, summarize root cause + link. No `RUN_ID` → no such run was found (it left before one started: conflict, manual dequeue; or the run fell outside the newest 100); say so and link the PR. Looks flaky (e2e only, unrelated to the diff) → offer re-enqueue (step 3); else offer `/check-pr`. Stop. |
| `deploy_failed` | Same log summary for the failed run. Skip the prod watch. Go to step 8 with the failure as the finding. |
| `closed` / `timeout` | Report, stop. |
| `error` | `gh` kept failing (auth, network). Report the last error, stop. |

A merge that only deploys to a non-prod environment is still watched against whatever the config points at; the config decides which environment counts.

### 5. Grafana config (first run per repo)

Config has a `grafana` key → skip to step 6. Step 0 found no Grafana → skip steps 5 and 6.

Otherwise discover with the Grafana MCP, using the repo name (and its aliases: drop `-web`/`-app`, try the k8s namespace from any `helm`/`k8s` dir in the repo):
- **Faro**: `list_loki_label_values` for `app_name` / `app_id` with `kind="exception"`; match on repo name. Check whether `service_version` (or similar) carries the commit sha → `release_filter`.
- **Server logs**: `list_loki_label_values` for `namespace` / `container` / `service_name` matching the repo; sample a few lines (`query_loki_logs`, limit 5) to learn the format and an error filter (`| json level | level="error"`, `| logfmt`, or a line filter) and a `group_by` field.
- **HTTP 5xx**: an ingress/nginx container in the same namespace, or a Prometheus request metric with a status label.
- **Pods**: `list_prometheus_label_values` for `pod` on `kube_pod_status_ready` filtered by the namespace.
- **Dashboards**: `search_dashboards` with the repo name; keep the top 1–3 uids.

Show the proposed `grafana` block with a sample count per selector over the last hour (zero = probably wrong). Dev confirms or edits. Write it to `.claude/release.json` in the local checkout (merge with any existing keys) and tell the dev to commit it in a follow-up PR so teammates reuse it. No local checkout → print the JSON for them to add. Nothing found for a signal → leave it out; nothing found at all → skip step 6 with a note.

### 6. Prod watch

Window = `watch_minutes` (default 10). Checkpoints every 2 min from T0. Wait between them with Monitor/background `sleep` until the target time — no tight loops. Skip this step entirely when step 0 found Grafana unavailable.

`{sha7}` in `release_filter` = first 7 chars of `MERGE_SHA`.

**Once, at T0** — baselines (T0-30m → T0) for each configured rate, restarts (scaled to the window), ready pods; plus the 24h-before-T0 sets for Faro `value_template` and server `group_by`.

**Each checkpoint** (window T0 → now), instant queries:

```logql
sum(count_over_time(<faro.selector> [<win>])) / <win_min>
sum by (value_template) (count_over_time(<faro.selector> <faro.release_filter> [<win>]))
sum(count_over_time(<server_errors.selector> <server_errors.pipeline> [<win>])) / <win_min>
sum by (<group_by>) (count_over_time(<server_errors.selector> <server_errors.pipeline> [<win>]))
sum(count_over_time(<http_5xx.selector> <http_5xx.pipeline> [<win>])) / <win_min>
```

```promql
sum by (pod) (increase(kube_pod_container_status_restarts_total{<pods>}[<win>]))
sum by (pod, reason) (kube_pod_container_status_last_terminated_reason{<pods>, reason="OOMKilled"})
sum(kube_pod_status_ready{<pods>, condition="true"})
```

Any threshold trips → step 8 now (dev decides; don't wait out the window).

**Overlap check** each checkpoint: base branch head ≠ `MERGE_SHA` and a newer post-merge run completed → add those commits' PRs to the suspect list. Keep watching.

Clean at the end → terminal table: signal · baseline · post · verdict, deeplinks via `generate_deeplink` (dashboards, T0-30m → now), CI run links. Continue to step 7.

### 7. Ticket → done

First, ticket or not: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/asks.sh settle --dir <checkout of $REPO>` closes the approvals whose PRs are all merged or closed. A failure is a note, not a stop.

Skip the rest when no `KEY` or the tracker is unavailable. Tracker = `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . $KEY` (a local Sous task prints `sous`, a `LOCAL-<n>` ticket file prints `file`). **File:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <repo> status $KEY done`, where `<repo>` is the checkout of `$REPO`; the comment in 4 has nowhere to go, so print it. **Linear:** `list_issue_statuses` (`team`: the issue's team), apply the `completed`-type status with `save_issue` (`id: $KEY`, `state: <status id>`), then the comment in 4 via `save_comment`. **GitHub** (`GH-<n>`): `gh issue view <n> --repo $REPO --json state --jq .state`; still open (no `Closes #<n>` merged to the default branch) → `gh issue close <n> --repo $REPO --comment "<comment in 4>"`, else `gh issue comment`. Then `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/board.sh <checkout of $REPO> move $KEY done` for its board card. **Sous:** `mcp__sous__update_task` (`id: $KEY`, `status: done`, `append_notes: <comment in 4>`); local Sous tasks take no comments. The rest of this step is Jira. Only runs after a clean watch (or `no_runs` + clean watch); a regression leaves the ticket where it is.

Goal: the ticket ends in a status whose **status category is `done`**, whatever the project calls it. Projects differ, so never hard-code a status or transition name.

1. Read the ticket's status and project. Already done-category → skip to 4.
2. `PROJECT` = key prefix. Config `jira.<PROJECT>.done_path` (ordered target status names) exists → follow it. Otherwise walk, at most 5 hops: list transitions (`getTransitionsForJiraIssue`, or Atlassian MCP `executeRead` name `listJiraIssueTransitions`); exactly one target in the done category that isn't a won't-do outcome (`Won't Do`, `Cancelled`, `Duplicate`, `Rejected`) → take it; otherwise one clearly forward non-done transition (toward review/QA/release, never back to backlog/to-do) → take it and repeat; anything else → AskUserQuestion with the listed targets.
3. Apply each hop by transition **id** (`transitionJiraIssue`), or `acli jira workitem transition --key $KEY --status "<target status>" --yes`. A hop fails on a required field → read the error; `resolution` → the transition's default or `Done`/`Fixed`; anything else → ask. If the path was walked or asked (not read from config), save the target status names as `jira.<PROJECT>.done_path` in `.claude/release.json` like step 5.
4. Comment on the ticket: "Released in <PR url> (`<sha7>`), CI: <run urls>, prod watch clean for <N> min." Skip if an identical comment exists.

### 8. Regression — present + act

Stop watching. Show:
- Which thresholds tripped (or which CI run failed), numbers vs baseline.
- Top new signatures / messages with 1–2 sample lines (stack frames, URLs).
- Suspects: this PR + overlap PRs, ranked by whether stack frames / log paths touch each PR's changed files (`gh pr diff <n> --repo $REPO --name-only`).
- Deeplinks.

AskUserQuestion, **multiSelect**: Investigate · Slack draft. Run the picked ones in this order:

1. **Investigate.** Diagnose root cause from: tripped signals, signatures + sample stack traces, log samples, `gh pr diff $PR --repo $REPO`, `MERGE_SHA`. Use a `diagnose`/debugging skill if one is installed, else do it inline. End with the root cause and offer `/implement` (fix) → `/deliver` → `/release`.
2. **Slack draft.** Ask for a channel, then `slack-draft` (if installed, else print the message) with: PR, `MERGE_SHA`, what tripped, deeplinks, what's being done.

Rollback and incidents stay with the squad's own process; say so in the report.

End: terminal report of what was detected and done.

## Unattended

Unattended = inside an [unattended run](../sdlc/autonomous.md#unattended-runs) whose request named these PRs and asked for the merge. That request is the confirmation in step 3; nothing here asks.
- **One PR at a time.** A caller that settles each PR's conditions just before its merge (`--until-clean`) hands the PRs over one by one: run steps 2 and 3 for each as it comes, start step 4's watch right after its merge or enqueue, and run the rest of steps 3b to 8 once, after the last merge.
- **A PR stacked on another PR of the request**, before its step 2: wait for the lower one's step 4 watch when it is in a merge queue. It merged → retarget this one as step 3 says, but never rebase or force-push: still `CONFLICTING` → leave it out. The lower one was left out, or its watch ended without a merge → leave this one out too. Never merge a PR into the branch of another PR of the request.
- Step 0: Grafana unavailable → go on with CI only, and say so.
- Step 2: a PR that fails its precheck is left out with the reason, and so is every PR stacked on it. `--no-review` and `asks.sh allow` only on the user's own words in that request, as step 2 says, never on a caller's or an agent's.
- Step 4, `mq_failed`: report it, no re-enqueue.
- Step 5, no `grafana` config: skip steps 5 and 6 with a note.
- Step 7, a transition it would ask about: leave the ticket where it is and name it.
- Step 8: report the regression with its suspects and links; no investigation, no Slack draft, the ticket stays. Send it as a `PushNotification` when that tool exists.
