---
name: review
description: "Review a PR, branch or diff, checked against its ticket's acceptance criteria, at three levels: quick (correctness), standard (+ standards and spec, verified), deep (+ security, blast radius, lenses). --focus adds a lens, --comment drafts a pending GitHub review, --fix hands findings to implement."
argument-hint: "[quick|standard|deep] [PR | branch | path] [--focus a11y|perf|design|\"text\"]... [--comment] [--fix]"
when_to_use:
  - /review
  - review this branch
  - review this PR
  - review my diff
  - deep review
  - review PR against its ticket
  - check this PR against the acceptance criteria
---

# review — three levels, separate axes, verified findings

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

**Arguments:** `$ARGUMENTS` = `[quick|standard|deep] [target] [--focus <lens or text>]... [--comment] [--fix]`. Level defaults to `standard`. Nothing here asks a question except the `--fix` gate.

## Levels

| Level | Axes | Axis model | Verifier |
|---|---|---|---|
| `quick` | Correctness (high confidence only) | Sonnet | none |
| `standard` | Correctness, Standards, Spec | Opus | one pass over all findings |
| `deep` | Correctness, Standards, Spec, Security, Blast radius, up to 2 auto lenses | Opus | one pass per axis |

`--focus` adds one lens axis per flag at any level, on top of the deep cap. At `quick`, a focus lens runs on Sonnet and skips the verifier like Correctness.

## Steps

### 1. Pin the diff

Resolve the target, first match wins:
- `owner/repo#N`, a PR URL, or a bare number (repo from `gh repo view`) → `PR`, written `owner/repo#N` everywhere below. Diff: `gh pr diff <N> --repo <owner/repo>`. Commits: `gh pr view <N> --repo <owner/repo> --json commits,headRefOid`. **Source tree**: a detached checkout of `headRefOid` at `<TMP>/review-<owner>-<repo>-<N>` — when the cwd's `origin` is `<owner/repo>`, `git fetch origin pull/<N>/head` then `git worktree add --detach <TMP>/review-<owner>-<repo>-<N> FETCH_HEAD`; otherwise `gh repo clone <owner/repo> <TMP>/review-<owner>-<repo>-<N>` then `git -C <TMP>/review-<owner>-<repo>-<N> fetch origin pull/<N>/head` and `checkout --detach FETCH_HEAD`. Remove it after step 7 (`git worktree remove` or `rm -rf`). `<TMP>` = `$TMPDIR`, or `/tmp` when it is unset (Linux); the owner and repo in the name keep two repos' PR #N apart.
- A ref (`git rev-parse --verify <arg>` succeeds) → diff `git diff <ref>...HEAD`; commits `git log <ref>..HEAD --oneline`; source tree = the repo root.
- Nothing → base = `git symbolic-ref refs/remotes/origin/HEAD` (short name); diff = `git diff $(git merge-base origin/<base> HEAD)` (includes uncommitted changes); commits `git log origin/<base>..HEAD --oneline`; source tree = the repo root. When the branch has an open PR (`gh pr view --json number,url`), record it as `PR`.

An **integration PR** (one long-lived branch into another, such as a release PR) is reviewed over the whole range since the merge base, which `gh pr diff` already is; never narrow it to the commits that look new (a recorded review of an earlier head, below, is the one exception). In the commit list, mark each commit already reviewed in its own PR with that PR and sha; every other commit counts as unreviewed, and "mostly reviewed" is unreviewed.

**Re-review: only the commits not reviewed yet.** With a `PR` and its current head as the reviewed diff (a PR target, or the branch target with a clean tree and `HEAD` = the PR's `headRefOid`), unless the user asked for a full review: `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh since <owner/repo> <N> <headRefOid> <merge base sha> <level> <source tree>` (merge base: `gh api repos/<owner/repo>/compare/<base>...<headRefOid> --jq .merge_base_commit.sha`).
- Exit 0 prints `{"from","tree","highs"}` → this is a re-review. Diff: `git -C <source tree> diff <tree> <headRefOid>`; commits: `git -C <source tree> log --oneline <headRefOid> ^<from> ^<merge base sha>`. `<tree>` is the reviewed head with the base branch merged in, so merges of the base add nothing but their conflict resolutions. The source tree stays the whole repo. `highs` are the earlier review's open high findings; step 4 checks each one. An empty diff skips step 3, never that check.
- Exit 1 prints `full: <why>` → review the whole diff and put the reason in the report's `Scope:` line.

Changed files = `git diff --name-only` of the same range (for a PR, the `+++ b/` paths in the diff); step 2 picks auto lenses from it. Empty diff (other than a re-review's) or unresolvable ref → print the reason and end with the report line, all counts `0`.

Save the diff once to `<TMP>/review-<short head sha>.diff` and hand subagents that path, so every axis reads the same bytes.

### 2. Gather sources

- **Spec** (standard, deep): a ticket ref in the branch name, PR title or PR body (`[A-Z]+-\d+`, `GH-<n>`, `Closes #<n>`) → follow `sdlc-kit:fetch-ticket` step 1 only (fetch and distill; it routes Jira, Linear, GitHub and Sous). Skip its status transition: reviewing never moves a ticket. Else a spec path in the arguments. Else a file under `docs/`, `specs/`, `plans/` matching the branch name. None → Spec is skipped with "no spec found".
- **Standards** (standard, deep): every repo file that documents how code is written — `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING.md`, `CODING_STANDARDS.md`, `docs/**/conventions*`, lint configs only for rules tooling does not enforce — plus [smells.md](smells.md).
- **Lenses**: each `--focus` value. A value matching a file in [lenses/](lenses/) loads that checklist; any other value becomes the lens brief verbatim, named `focus-<n>`.
- **Auto lenses** (deep only): pick at most 2, in this order, from what the changed files touch:
  - `accessibility`: UI templates or components (`.svelte`, `.tsx`/`.jsx` rendering markup, `.vue`, `.html`, `.css`).
  - `performance`: queries, ORM calls, loops over collections in request paths, render-hot components, bundle entry points.
  - `design`: a new module or package, or a changed exported signature.
  Skip any lens already named by `--focus`. Record the reason for each pick ("accessibility: 4 .svelte files").

### 3. Run the axes

Spawn every axis as a parallel subagent in one message (`subagent_type: "general-purpose"`, model per the level table, description `review:<axis>` in lowercase, e.g. `review:blast-radius`, `review:lens-performance`). Each prompt carries exactly: the diff path, the source tree path (read-only), the PR title and description when there is a `PR`, the commit list, the axis brief below, and the shared rules; no hints about where to look, so the axis forms its own view; Standards also gets the standards file list and the full text of `${CLAUDE_PLUGIN_ROOT}/skills/review/smells.md`, Spec the distilled spec, and each lens the full text of its checklist. Axes never see each other's output. On a re-review, also tell each axis: "This diff holds only the changes since the PR's last review at `<from>`; the rest of the PR is already reviewed. Report defects these changes introduce or leave half-fixed, not requirements or tests that are merely absent from this diff."

**Shared rules** (paste into every axis prompt):

> Every finding cites `file:line` on the new side of the diff and the evidence you read there. Read surrounding code and callers before claiming a defect. Rate each finding `severity` (`high`: wrong behavior, data loss, security, outage; `medium`: likely bug or clear rule breach; `low`: judgement call) and `confidence` (`high`, `medium`, `low`). Skip anything a linter or formatter enforces. Zero findings is a good result. Under 400 words. End with one line: `FINDINGS: [{"file":"","line":0,"severity":"","confidence":"","issue":"","fix":""}]`.

**Axis briefs:**

- **Correctness**: wrong logic, unhandled inputs or states, off-by-one, null paths, race conditions, swallowed errors, broken error handling, tests that would pass without the change. At `quick`, report `high`-confidence findings only (and the orchestrator drops any others an axis returns at `quick`).
- **Standards**: (a) each place the diff breaks a documented repo standard, citing the source file and rule; (b) each smell from the pasted `smells.md`, named and quoted. Documented standards can be hard breaches; smells are always `low` severity, and a documented repo standard overrides the smell.
- **Spec**: (a) requirements missing or partial; (b) behavior in the diff nobody asked for; (c) requirements that look implemented but wrong. Quote the spec line for each.
- **Security**: injection, authn/authz gaps, secrets in code or logs, unsafe deserialization, SSRF, path traversal, PII exposure, unsafe defaults. Trace untrusted input from its entry point.
- **Blast radius**: for each changed exported symbol, signature, config key, route, event or schema, grep the repo for callers and consumers outside the diff; report each one the change breaks or silently alters.
- **Lens `<name>`**: apply every item of the lens checklist (or the free-text brief) to the diff.

### 4. Verify (standard, deep)

Spawn the verifier (`subagent_type: "general-purpose"`, `model: "opus"`, description `review:verify`): one call over all findings at `standard`, one call per axis at `deep`, in parallel. Prompt with the diff path and the findings:

> You are checking review findings before anyone reads them. Assume each is wrong until the code proves it. For each: open the cited `file:line`, read callers and tests, and decide `confirmed` (the defect exists as stated), `downgraded` (real, but lower severity — give the new one) or `dropped` (not true, stale, or no evidence). When a bug claim is cheap to reproduce, run it. Return one line: `VERDICTS: [{"i":0,"verdict":"","severity":"","why":""}]`.

Keep `confirmed` and `downgraded` findings. Count `dropped` for the report.

**Earlier highs** (a re-review with `highs`, at every level, `quick` too): spawn one more verifier (description `review:earlier-highs`) with the re-review diff path, the source tree path and the `highs`:

> An earlier review of this PR left these high-severity findings open. Assume each is still open until the code proves otherwise. Lines may have moved: find the code each one describes in the source tree, read its callers and tests, and decide `resolved` (cite the `file:line` that fixes it) or `open`. When unsure, `open`. Return one line: `EARLIER: [{"i":0,"verdict":"","file":"","line":0,"why":""}]`.

A caller (`release --until-clean`) may also hand over earlier findings with ids, of any severity: check them the same way, on a full review too, and report each id with its verdict and evidence.

Every one without a `resolved` verdict stays a finding of this review, at its own severity: it goes in the report, the counts, the marker and step 7's table.

### 5. Report

Start with `Scope:` — `changes since <from> (reviewed earlier)` on a re-review, else `whole diff`, with the `full:` reason when there is one. On a re-review with `highs`, then an `Earlier highs` section: each one, `resolved` or `open`, with its evidence. Then print one section per axis that ran, in this order: Correctness, Standards, Spec, Security, Blast radius, then lenses. Each finding: `` `file:line` · severity · confidence · issue → fix ``; an axis with none prints `No findings.` Keep axes separate: never merge, dedupe across axes, or rank across them. Skipped axes say why (`Spec: no spec found`). Deep lists its auto-lens picks with their reasons.

Close with one sentence per axis naming its worst finding, or "clean".

**Review marker.** When there is a `PR` and the reviewed diff is its current head (a PR target, or the branch target with a clean tree and `HEAD` = the PR's `headRefOid`): `bash ${CLAUDE_PLUGIN_ROOT}/skills/review/reviewed.sh mark <owner/repo> <N> <level> <headRefOid> <merge base sha> - <<'EOF'` with every high finding reported, earlier ones still open included, as one JSON array on stdin (`[{"file":"","line":0,"issue":""}]`, `[]` when none), then `EOF`. The marker stores them, so the next re-review can check them. The merge gate needs it to merge into the default or a protected branch; a push that changes the PR's added or removed lines, or moves them, makes it stale (a rebase or a merge of the base that leaves them alone doesn't, even when the base changed the lines next to them), [`release`](../release/SKILL.md#2-gate-precheck-every-pr) reviews the commits pushed since before it merges, and a marker with high findings open blocks the merge.

### 6. `--comment`

Needs a `PR`; without one, say so and skip. No `medium` or `high` finding → skip, `commented: 0`. Otherwise run, as one command:

```
bash ${CLAUDE_PLUGIN_ROOT}/skills/review/pending-review.sh <owner/repo> <N> <<'EOF'
[{"path": "...", "line": 0, "body": "[<axis>] <issue> — <fix>"}]
EOF
```

with one object for every reported finding with severity `medium` or `high`. The script opens one pending GitHub review pinned to the PR head: findings on diff lines become inline comments, the rest a list in the review body. Print its output line. A pending review is visible only to the user until they submit it on GitHub; never submit it. While it is pending, Sous can't submit its own drafts on that PR (GitHub allows one pending review per person), so say so when the user also has Sous drafts there. Exit `3`: the user already has a pending review on the PR; print the output and skip. Any other non-zero exit: print the error and skip. `commented` counts the findings posted (`0` on any skip).

### 7. `--fix`

Show the reported findings as a numbered table (`# │ axis │ file:line │ severity │ confidence │ fix`); `high`/`medium` with `high`/`medium` confidence default to apply, the rest to skip. A `PR` whose checkout fails the first check of [review mode](../implement/modes/review.md) (its branch, its head, no uncommitted changes) → print the table, say what is in the way, and stop here. One gate (AskUserQuestion: "Apply the defaults?" apply / edit / skip all). Invoke `sdlc-kit:implement` in **review mode** with the checkout of the reviewed branch as `DIR` (never step 1's detached source tree), its base and the approved items (id, file:line, fix). It returns after green local checks and a local commit. Pushing it is a gate action when the branch is shared and the user did not ask for the push: `asks.sh check push <owner/repo>@<branch>` first ([Asks](../sdlc/SKILL.md#asks)).

## Unattended

Unattended = inside an [unattended run](../sdlc/autonomous.md#unattended-runs) past its gate or `SDLC_UNATTENDED=1`. Step 7 prints the table and applies the defaults without waiting; in a `/sdlc chain` run the defaults are its [fix bar](../sdlc/chain.md#fix-bar).

## Report line

The last line, bare, outside any code fence, nothing after it, one line of valid JSON:

```
REVIEW: {"level":"quick|standard|deep","target":"<owner/repo#N, ref or branch name>","axes":["correctness"],"findings":0,"high":0,"medium":0,"low":0,"dropped":0,"commented":0,"fixed":0}
```
