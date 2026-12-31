---
name: deliver
description: "Ship the current branch: local checks (test, lint, typecheck), commit, push, open the PR, then hand off to check-pr. Use after implement, or on \"ship it\" / \"open the PR\"."
---

# Deliver a Branch

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Local checks green → commit → push → PR → `check-pr`.

Runs in one checkout, `DIR` (the worktree `sdlc` hands over, else the cwd's repo). Never rely on `cd`: use each tool's own dir flag (`git -C <DIR>`, `npm --prefix <DIR>`, `make -C <DIR>`, … as in `implement`), `gh … --repo <org/name>`, or a `(cd <DIR> && …)` subshell when a tool has none. One human gate: the **PR preview** (step 5), skipped when chained from `implement` (the PR opens as a draft instead); step 3 asks only when no test command resolves. Everything after it runs unprompted, except that `check-pr` pauses at `pr-feedback`'s verdict gate when the PR has open review feedback. See **Unattended** for `sdlc` runs.

## Steps

Stop and surface the problem whenever a precondition fails.

### 1. Preflight

1. `git -C <DIR> rev-parse --is-inside-work-tree` — not a repo → stop. `<org/name>` = the repo part of `git -C <DIR> remote get-url origin`.
2. Base branch = the base `implement` handed over with the worktree, else `git -C <DIR> symbolic-ref refs/remotes/origin/HEAD` (short name). Current branch equals base → stop.
3. Ticket key = first `[A-Z]+-\d+` in the branch name (may be absent).

### 2. Sync with base

`git -C <DIR> fetch origin`. If `git -C <DIR> rev-list --count HEAD..origin/<base>` > 0: `git -C <DIR> merge --no-edit origin/<base>`. Never rebase, so a pushed branch never needs a force-push. Conflicts → for each file in `git -C <DIR> diff --name-only --diff-filter=U`, read both sides' intent (`git -C <DIR> log --oneline origin/<base> -- <file>`), keep both where compatible, else take upstream and reapply the branch's intent on top; never invent behavior. `git -C <DIR> diff --check` clean → `git -C <DIR> add <files>` and `git -C <DIR> commit --no-edit`. A conflict where both sides change one behavior incompatibly → `git -C <DIR> merge --abort`, stop and ask.

After syncing, when there is a ticket key: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> check <KEY>`. `changed` (conflict resolution or later commits altered the branch's own diff) → re-run `implement` step 8.5 on it, however small the change looks (no judgment call on triviality; `refresh` is only for the kit's own fix commits and refuses until this `record`), commit any fixes it applies (`[<KEY>] address self-review findings`, body per its step 4), and record the new id (its step 5). `same` or `none` → the self-review verdict stands.

### 3. Local checks

Also run by `implement` review mode before it commits.

Resolve three commands — **test**, **lint**, **typecheck**:
1. Reuse the commands `implement` step 6 resolved in this session; otherwise resolve them the same way, per [`implement/test-command.md`](../implement/test-command.md) (one `detect-commands.sh` call).
2. The repo's rules say what a change must pass and what to leave out ([`test-command.md`](../implement/test-command.md)); a suite they hold back is not a missing check. Say which one was left out, and by which line.
3. Lint or typecheck still `null` → skip that check and say so.

Print the resolved commands (`<test> · <lint> · <typecheck>`) and run all three. Run **test** as `bash ${CLAUDE_PLUGIN_ROOT}/skills/deliver/full-run.sh run <DIR> "<test>"`, in the background when it may take over ten minutes: one full run at a time on this machine, so it may wait for its turn first. Exit 75 = the turn never came and nothing ran: not a red check, run it again. Ask (AskUserQuestion: "Local checks?") only when no test command resolves. Exception: when `implement` step 9 ran the full test suite green in this session and no file changed since, reuse that result instead of rerunning **test**.

**AC trace** (only when there is a ticket key): get the ticket's `T#` lines (`fetch-ticket` step 1, or the ones already in this session). For each `T#` not tagged `manual`, look for its ID in an added line of any test file in the branch diff — a file whose path contains `test`, `spec` or `__tests__` (any case), so `__tests__/foo.ts`, `foo.spec.tsx`, `test_foo.py` and `FooTest.java` all count:

```bash
git diff origin/<base>...HEAD --diff-filter=AM -- . | grep -E '^\+\+\+ b/.*(test|spec|Test)|^\+.*\bT<n>\b'
```

A `T<n>` hit must follow a `+++ b/<test file>` header. No match → red, with diagnosis "T<n> (AC<m>) has no test". A `T#` with a `Visual: T<n> — <screenshot>` line in the branch's commit bodies (`git -C <DIR> log origin/<base>..HEAD --format=%B`) is proven by that screenshot and needs no test. Manual `T#`s are not traced; list them in the PR body under **Manual checks**.

Done when every command and the trace has run (or been reused) and its result is recorded.

### 4. Red checks

Any command or the trace red → diagnose each failure to a root cause (file:line + why), report them, and offer (AskUserQuestion: "Run /implement fix mode with this diagnosis?" yes / stop) to run `/implement` in **fix mode** with that diagnosis as context. Stop here: nothing is committed or pushed on red. After implement returns green, restart at step 3 and re-run every check (test, lint, typecheck, AC trace), never only the one that failed.

### 4b. Self-review

One review per diff. With a ticket key, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> check <KEY> reviewed`:
- `same` and `git -C <DIR> status --porcelain -- ':(top,exclude).sdlc'` is empty → `implement` step 8.5 reviewed this exact diff on the axes of `review standard` and found nothing to fix (`implement` records this id only then, and no `refresh` moves it): its review stands, with no findings open, and no review runs here. The script's answer decides, never your memory of the session.
- Otherwise (`none`, `changed`, uncommitted changes, or no ticket key) → load `sdlc-kit:review` (Skill tool) with `standard` against `<DIR>`'s branch (no target, so it diffs from the merge-base, uncommitted changes included). Run its commands with `git -C <DIR>`. Done when its `REVIEW:` line prints.

Step 6.6 records either one for `release`.

A `high`-severity finding → treat it like a red check: offer (AskUserQuestion: "Run /implement fix mode on the review findings?" yes / ship anyway / stop) and, after a fix, restart at step 3; the fix follows the repo's changelog convention, as [review mode](../implement/modes/review.md) says. Other findings carry into the step 5 preview.

### 4c. Proof

Ticket key only; runs after every fix, so the PR's Proof section covers what ships. `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> check <KEY> proof`:
- `none` → no proof ran (`--no-prove`); say so in the PR body.
- `same` and `git -C <DIR> status --porcelain -- ':(top,exclude).sdlc'` is empty → the proof stands, as partial when it was.
- Otherwise (`changed` after a merge or fix commit, or uncommitted fix-mode changes) → re-run `implement` step 9.6 on `<DIR>` (its fix round included; a fix restarts at step 3). Record the new id after step 6.1 commits: `patch-id.sh <DIR> <base> record <KEY> proof`.

### 5. PR preview

All green and reviewed → show in one message:
- Self-review findings from step 4b (or "self-review clean"; a reused review: "reviewed in `implement` 8.5, clean").
- Commit message for uncommitted changes (only if `git status --porcelain -- ':(top,exclude).sdlc'` is non-empty; file tickets under `.sdlc/` are never committed), per the `commit-messages` skill.
- PR title: `[KEY] <summary>` (no key → plain summary).
- PR body: fill the repo's `.github/PULL_REQUEST_TEMPLATE*` (if any) using the `pr` step per [`builtin.md`](../implement/builtin.md) (configured skill, else `mattpocock-skills:pr` when it is in the session's skill list, else the builtin PR body); link the ticket when a key exists (tracker per `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/tracker.sh <DIR> <KEY>`): Jira `<site>/browse/<KEY>`, the site from the ticket URL, the Atlassian MCP's `getAccessibleAtlassianResources` or `acli jira auth status`; Linear the issue's `url` from `get_issue`; GitHub (`GH-<n>`) a `Closes #<n>` line, no URL; Sous the bare `<KEY>` (naming it links the PR in Sous), no URL; file (`LOCAL-<n>`) the bare `<KEY>`, no URL, since the ticket file is local.
- PR body **Proof** section, from the latest `PROVE-IT:` verdict in this session or the newest run folder in the evidence dir (its `strategy.md` and `commands.log`): the commit it covers (`git -C <DIR> rev-parse --short HEAD` when it ran), strategy and its source, the commands run, pass / fail / skipped / unproven per AC (a partial proof opens the section with `Partial:` and the unproven ACs), and the evidence itself, laid out as prove-it step 8.1 says with `{{EVIDENCE}}` placeholders (visual states side by side as base, branch and diff), plus the list of files step 6.2 will upload. Nothing is pushed before the gate. Later fix commits (check-pr, pr-feedback) don't re-prove; the named commit tells reviewers what was proved. No proof ran → one line saying so and why.
- `Visual:` and `Leftover:` lines from the branch's commit bodies: a **Visual checks** and a **Known leftovers** list in the PR body (none → no section). Show each screenshot from the run folder that step 6.2 uploads as an image through `{{EVIDENCE}}`; never put a local path in the PR body.
- Base branch.

Chained = `implement` step 10 committed this branch in this session (its plan approval covers the PR). Chained → print the preview, open the PR as a **draft** in step 6.4, and say in the summary that `gh pr ready <N>` publishes it. Otherwise wait for one confirmation (AskUserQuestion: "Open this PR?" yes / edit / cancel). Edits requested → revise and re-show.

### 6. Ship

1. Changelog fragment: when `<DIR>/.claude/release.json` has `version`, write `<DIR>/<version.fragments, default changes>/<branch with / as ->.md` holding this change under `### Added`, `### Changed`, `### Fixed` or `### Removed`, one bullet per user-visible change (none → skip). `release` builds the version from these; a PR never edits the changelog or the version itself.
   Commit, if dirty: `git -C <DIR> add -- <each file this run changed>` (never `-A` or `.`; leave stray files such as `node_modules.relink/` or `.prove-it/` unstaged and name them in the report), then `git -C <DIR> commit -F - <<'EOF'`, then, with a ticket key, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> refresh <KEY>` (fix-mode commits are the kit's own).
2. `git -C <DIR> push -u origin HEAD` — its own Bash call. Pushing to a shared branch (one others commit to, or the base) that the user did not ask for in this turn is a gate action: `asks.sh check push <org/name>@<branch>` first ([Asks](../sdlc/SKILL.md#asks)). In a factory run (`/tmp/sdlc-guard/<KEY>.unattended` exists), always run `asks.sh check push <org/name>@<branch> --factory <KEY>` before the push; exit 1 → hard stop, for the PR too.
   Then, when the PR body has `{{EVIDENCE}}` placeholders, in the Proof section or under **Visual checks** (no proof ran → the run folder is the one the `Visual:` lines name): `bash ${CLAUDE_PLUGIN_ROOT}/skills/prove-it/pr-evidence.sh <DIR> <KEY, else the branch name with / as -> <run folder>`, its own Bash call (in a factory run only when `asks.sh check push <org/name>@proof-assets/<KEY> --factory <KEY>` passes; else drop the evidence lines). Replace every `{{EVIDENCE}}` with the URL prefix it prints; no output (no images or videos) → drop the evidence lines. The body never ships with the literal text `{{EVIDENCE}}`.
3. `gh pr list --repo <org/name> --head <branch> --state open --json url --jq '.[0].url'`. A URL → that PR already exists (an earlier run of this ticket): capture it and skip to step 7.
4. `gh pr create --repo <org/name> --head <branch> --base <base> [--draft when chained] --title "<title>" --body-file - <<'EOF'` with the body on stdin (no temp file: `.git/` and `.claude/` writes are refused as sensitive), as its own Bash call. Capture the PR URL.
5. With a `KEY` whose tracker (`tracker.sh <DIR> <KEY>`) is `sous`: `mcp__sous__link_pull_request` (`task: <KEY>`, `pr: <url>`). Bookkeeping: a failure is a note, not a stop.
6. Record the step 4b review on the PR (a reused `implement` 8.5 review too, with `[]`), so `release` needs no review of its own, with the high findings still open after 4b's fixes: `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh mark <org/name> <N> standard <headRefOid> <merge base sha> - <<'EOF'` with those findings as one JSON array on stdin (`[{"file":"","line":0,"issue":""}]`, `[]` when none), then `EOF` (`headRefOid` from `gh pr view <N> --repo <org/name> --json headRefOid`; merge base from `gh api repos/<org/name>/compare/<base>...<headRefOid> --jq .merge_base_commit.sha`).
7. Medium and low findings left from step 4b never hold the release, and only the ones worth doing become tickets: spawn a fresh `sdlc-kit:verifier` (description `follow-ups <N>`) with `mode: follow-ups`, the PR URL, `<DIR>` and those findings, and pipe its final message into `bash ${CLAUDE_PLUGIN_ROOT}/skills/deliver/follow-ups.sh file <org/name> <N> --board <DIR>` (`<<'EOF'` … `EOF`). It opens one small issue per finding worth doing, puts it on the repo's project board when there is one, and comments the rest on the PR. `tracker.sh` names a tracker other than `github` → `--print` in place of `--board <DIR>`, and create the printed tickets there, with the labels it prints (a label the tracker refuses → without it); add `--follow-up` as well when this PR's own ticket carries `review-follow-up` or says `Raised in #<n>.` under Context. None left → skip. Bookkeeping: a failure or a guard's denial is a note, not a stop.

### 7. Watch CI

Invoke `/check-pr <url>` directly. Done when check-pr returns its report.

### 8. Summary

Report: PR URL, check-pr outcome (CI green/red, review feedback applied). If running in a worktree (`git rev-parse --git-common-dir` ≠ `--git-dir`), add the worktree path and the cleanup command for after merge: `git worktree remove <path>`.

## Unattended

Unattended = inside an [unattended run](../sdlc/autonomous.md#unattended-runs) past its gate. Inside such a run:
- Step 2: resolve a conflict as written, then test and review the result: never reuse an earlier test run or skip the `changed` re-review. Both sides changed one behavior in ways that can't both hold, or you can't tell → `git -C <DIR> merge --abort` and hard stop naming the files and the two behaviors.
- Step 3: use the resolved commands, no question.
- Step 4: run `implement` fix mode with the diagnosis, no question; after `sdlc`'s `MAX_FIX_ATTEMPTS` red restarts → hard stop.
- Step 4b: a `high`-severity finding runs `implement` fix mode with it, no question; it counts toward the same `MAX_FIX_ATTEMPTS`. In a `/sdlc chain` run, so does everything else under its [fix bar](../sdlc/chain.md#fix-bar), all in one batch.
- Step 5: resolve the `pr` skill per [`builtin.md`](../implement/builtin.md) with no question (a missing named skill falls back to the builtin), print the preview, continue without waiting.
- Step 6: push plainly, never force. Never `--draft`: an unattended PR opens ready. Right after `gh pr create` (or finding the existing PR): `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh pr-open <KEY>`.
- Step 7: the hook stays silent; invoke `/check-pr <url>`.