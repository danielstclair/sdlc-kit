# Factory batch: steps 1–4

Read from [`../factory.md`](../factory.md) **Steps** when the user typed `/sdlc` with items to run as a batch, before its step 5. Steps (`step 5.2`, `step 6`, `step 7`) and bold section names without a link are in [`../factory.md`](../factory.md), where `RUN` and `H` are defined.

### 1. Gate phase — all human approvals up front

Above every preview's reply line add: `Approving queues this ticket for an autonomous sdlc run.` Approved → capture the key. Cancel → drop that item.
- Descriptions: apply `create-ticket` in create mode, unchanged; its preview always shows here (`create-ticket` **Approval**).
- Keys: apply `sdlc` phase 1 check mode. Passing the quality gate needs no preview; failing it gets the restructure preview here, so the worker passes.
- Only `ready-for-agent` tickets go on: one the human leaves `ready-for-human` (at `create-ticket`'s Readiness or check mode's question) is dropped, printed as `skip <KEY>: ready-for-human — <reason>`.

### 2. Resolve each key's repo

First match wins:
1. `KEY@path` → that path.
2. The ticket's `Repo: <org>/<name>` Pointers line → `bash $RUN repo <org>/<name>` (looks in `repos.json`, else scans `SDLC_REPO_ROOTS`, colon-separated, for a checkout whose `origin` matches, and caches it). Exit 1 = not found.
   File ticket (`LOCAL-<n>`): the ticket exists only in the repo it was written in, so skip this rule: the cwd repo (rule 3) unless given `@path`.
   Sous ticket with no such line: the `repo` of its one linked PR (`mcp__sous__get_task` `pull_requests`), resolved the same way; none or several → next.
3. The cwd repo: `git rev-parse --show-toplevel`.

### 3. Preflight once per key

For each `KEY@dir`: `bash $RUN preflight <dir> <KEY>` — per key, not per repo, because one repo's keys can resolve to different trackers (a local Sous task or a file ticket beside Jira tickets). Exit 1 → drop that key and print its output verbatim (each `FAIL` line carries its fix). Print `WARN`/`INFO` lines too: `INFO` lists the repo's Bash `deny`/`ask` rules the guard will enforce, so the human knows which prompts to expect.

### 4. Enqueue

`bash $RUN enqueue KEY@dir KEY@dir …` — one call, one batch id. A key already in the queue is skipped: use `retry`.

No `MAX=n` in the arguments → ask the human once, after enqueueing (AskUserQuestion: "How many runs at once, machine-wide? Each run's permission prompts come to you."; options `1`, `2 (Recommended)`, `3`). Pass the answer to step 5.2's `claim`. `resume`, `retry` and refills after a `finish` never ask: they keep the current max.

Then `bash $RUN away on` when the arguments had `--away`, else `bash $RUN away off`. `resume`, `retry` and refills keep the current mode.
