---
name: release
description: "Merge a PR and verify it: precheck gates, merge (queue or squash), watch post-merge CI/CD and Grafana, then move the ticket to done. On regression, report and offer an investigation or Slack draft."
argument-hint: "[PR number | PR URL]"
disable-model-invocation: true
---

# Release a PR

On Codex, follow the [Codex runtime notes](../codex.md) for tool calls and skill paths.

Gates → merge → CI/CD → prod watch → ticket done (or regression options).

Works in any repo. Nothing here assumes one developer's machine: repo specifics live in the target repo's `.claude/release.json` (discovered on first run, see step 5), tracker specifics come from the ticket's own workflow. No config and no Grafana MCP → merge, watch CI/CD via `gh`, and skip the prod watch with a note.

Human gates: merge confirmation (step 3), Grafana config confirmation on first run per repo (step 5), Jira path choice when ambiguous (step 7), option pick on regression (step 8). Everything else runs unprompted. Stop and surface the problem whenever a step fails.

| Name | Value |
|---|---|
| `ATLASSIAN_CLOUD_ID` | `id` from Atlassian MCP `getAccessibleAtlassianResources` whose `url` matches the `Site:` of `acli jira auth status` (only one site → that one) |
| Config | `<repo root>/.claude/release.json` — shape in `${CLAUDE_PLUGIN_ROOT}/skills/release/release.example.json`; every key optional |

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

### 1. Resolve PR

Arg = PR number or PR URL. No arg → `gh pr view --json number,url` from the current branch. `REPO` = `owner/name` from the URL, else `gh repo view --json nameWithOwner --jq .nameWithOwner`. Read `.claude/release.json` from the local checkout of `REPO` if one is the cwd, else `gh api repos/$REPO/contents/.claude/release.json --jq .content | base64 --decode` (missing → no config yet).

Ticket `KEY`: first `[A-Z][A-Z0-9]+-\d+` in the PR title, then head branch, then body. None → note "no ticket" and skip step 7.

Tracker, with a `KEY`: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . <KEY>` (`file`, `jira`, `linear`, `github` or `sous`). File: `.sdlc/tickets/<KEY>.md` exists, else warn. Jira: Atlassian MCP `atlassianUserInfo`, else `acli jira auth status`. Linear: `mcp__linear-server__whoami`. GitHub: covered by `gh auth status`. Sous: `mcp__sous__list_projects`. Fails → warn ticket bookkeeping will be skipped; continue.

### 2. Gate precheck

```bash
gh pr view $PR --repo $REPO --json state,isDraft,reviewDecision,mergeable,title,headRefOid,baseRefName
gh pr checks $PR --repo $REPO --required
```

Need: `OPEN`, not draft, `reviewDecision` `APPROVED` (or empty when the repo requires no review), `mergeable` not `CONFLICTING`, required checks all pass (`no required checks reported` counts as passing), `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/asks.sh check merge $REPO#$PR --sha <headRefOid>` exits 0 (every condition of the user's asks met at this head), and, into the default or a protected branch, `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh check $REPO $PR <headRefOid>` exits 0 (the `merge-gate.sh` hook enforces both). Otherwise list what's missing; red/pending checks → offer `/check-pr $PR`. Stop.

### 3. Confirm merge

```bash
bash ${CLAUDE_PLUGIN_ROOT}/skills/release/merge.sh $REPO $PR --dry-run
```

Show PR title, `KEY`, and the `MODE` ("add to merge queue" or "squash and merge"). Wait for yes. Then `bash ${CLAUDE_PLUGIN_ROOT}/skills/release/merge.sh $REPO $PR --head <headRefOid>`, with the `headRefOid` from step 2: GitHub refuses the merge if anyone pushed after the precheck. Fails → show gh's error (branch protection, missing permission, head moved: rerun step 2) and stop.

Merged → the PR's sdlc-kit run state is done with: `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh sig-clear $REPO $PR`, and with a `KEY`, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh clear $KEY`.

### 4. Watch CI/CD (zero tokens)

Run in background, wait for the exit notification — don't poll:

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

Skip when no `KEY` or the tracker is unavailable. Tracker = `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh . $KEY` (a local Sous task prints `sous`, a `LOCAL-<n>` ticket file prints `file`). **File:** `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/ticket-file.sh <repo> status $KEY done`, where `<repo>` is the checkout of `$REPO`; the comment in 4 has nowhere to go, so print it. **Linear:** `list_issue_statuses` (`team`: the issue's team), apply the `completed`-type status with `save_issue` (`id: $KEY`, `state: <status id>`), then the comment in 4 via `save_comment`. **GitHub** (`GH-<n>`): `gh issue view <n> --repo $REPO --json state --jq .state`; still open (no `Closes #<n>` merged to the default branch) → `gh issue close <n> --repo $REPO --comment "<comment in 4>"`, else `gh issue comment`. **Sous:** `mcp__sous__update_task` (`id: $KEY`, `status: done`, `append_notes: <comment in 4>`); local Sous tasks take no comments. The rest of this step is Jira. Only runs after a clean watch (or `no_runs` + clean watch); a regression leaves the ticket where it is.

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
