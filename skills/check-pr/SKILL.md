---
name: check-pr
description: "Watch a PR's CI to green. Fixes failures the diff caused with the project's own tooling, reports the rest, and hands open review feedback to pr-feedback. Any GitHub repo or CI provider. Offered after `gh pr create`."
argument-hint: "[PR number | PR URL]"
---

# PR Remediation Skill

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Autonomous CI watchdog and review feedback agent for PRs in any GitHub repo, whatever the language or CI provider.

## Behavior

- **All CI waiting runs in shell** — zero tokens for green PRs with no review comments (common case)
- **Provider-agnostic:** watches every check `gh pr checks` reports — GitHub Actions plus external check runs and statuses (CircleCI, Buildkite, Jenkins, Vercel, …)
- **Fixes automatically:** failures plausibly caused by the PR's diff — lint, format, typecheck, build/compile, tests — using the commands the project itself uses
- **Reports only:** flaky, infra, secrets, timeout, external-service, or diff-unrelated failures (PR comment with check name, cause, link)
- **Tiered fix attempts:** Haiku diagnoses, then a fixer works in place on the PR branch checkout — Sonnet, Sonnet again with the last attempt's leftovers, then Opus — then it reports. A failure signature already seen (this run or an earlier `sdlc` round) skips straight to the next tier. One CI verification at the end covering CI-fix and review pushes
- **Applies review feedback via `pr-feedback`:** when unresolved threads or `CHANGES_REQUESTED` reviews exist (bots included), hands off to `pr-feedback` — Opus verifies each item's accuracy, **one human gate** on the verdict table, then `implement` (review mode) applies, `pr-feedback` pushes, replies, and asks each bot whose items were applied to re-review (e.g. `@unblocked review`)
- **Skipped/neutral checks count as pass; a PR with no checks counts as pass**
- **Never merges the PR**
- **Reports at the end when there is work to report:** one PR comment + in-conversation summary

## Invocation

```
/check-pr                                         # current branch's open PR (must be inside a GitHub repo checkout)
/check-pr 1234                                    # bare PR number in the cwd's repo
/check-pr https://github.com/owner/repo/pull/1234 # full URL — any repo, from anywhere
```

## Auto-trigger

The plugin hook `on-pr-create.sh` (a `PostToolUse` Bash hook in the plugin's `hooks/hooks.json`) fires after any `gh pr create`. It extracts the new PR URL and injects a one-line hint that `/check-pr <url>` can watch it. It never asks and never launches, stays silent for non-PR commands, and stays silent in unattended `sdlc` runs (`deliver` invokes `check-pr` itself).

## Unattended

Inside an [unattended run](../sdlc/autonomous.md#unattended-runs) past its gate nothing here asks: steps run as written, and `pr-feedback` applies its own unattended rule at its gate. Also:
- After step 2, when `REPO_DIR` is set and `gh pr view <PR> --repo <REPO> --json mergeStateStatus --jq .mergeStateStatus` is `BEHIND` or `DIRTY`: `git -C <REPO_DIR> fetch origin`, `git -C <REPO_DIR> merge --no-edit origin/<base>`, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <REPO_DIR> <base> check <KEY>`, skipped as `changed` when there is no ticket key (`changed` → re-run `implement` step 8.5 as `deliver` step 2 does, with no judgment call on how small the change is, and never `refresh` in its place; `same`/`none` → skip it), `git -C <REPO_DIR> push`, then re-run step 1's `gh pr view` for the new `HEAD_SHA`. Never rebase or force-push. Conflicts → resolve and commit as [`deliver`](../deliver/SKILL.md) step 2 and its Unattended rule say, and before the push run `deliver` steps 3 to 4c on the result, whatever `patch-id.sh` says. Both changes can't stand → that rule's abort and hard stop.
- Before each `ci.sh wait` (steps 3, 8): `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh ci <KEY>`. Before step 7: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh fixing-review <KEY>`.

## Steps

Run every command below as its own plain call: no shell functions, loops, or `VAR=$(…)` assignments; carry values forward yourself.

1. **Detect REPO, PR, BRANCH, and HEAD_SHA.** Parse the arg:

   - **Full GitHub URL** (`https://github.com/<owner>/<repo>/pull/<n>`): `REPO` = `<owner>/<repo>`, `PR` = `<n>`. Any repo works.
   - **Bare number or no arg:** `REPO` = output of `gh repo view --json nameWithOwner --jq .nameWithOwner` (the cwd's repo). It fails only when the cwd is not in a GitHub repo checkout → stop and ask for a PR URL. Bare number → `PR` = the arg; no arg → `PR` = output of `gh pr view --json number --jq .number` (the current branch's open PR; none → stop and say so).

   Then:
   ```bash
   gh pr view <PR> --repo <REPO> --json headRefName,headRefOid,baseRefName --jq '.headRefName + " " + .headRefOid + " " + .baseRefName'
   ```
   → `BRANCH`, `HEAD_SHA` and `<base>`. `<KEY>` = the first `[A-Z][A-Z0-9]*-[0-9]+` match in `BRANCH` (none → no key; skip the steps that need one).

2. **Resolve REPO_DIR** (the local checkout to fix in), first match wins:

   a. **A worktree already on the branch** (covers `sdlc` worktrees under `.claude/worktrees/<branch>`; a subagent's cwd is not the worktree): when the cwd's repo is `REPO`, run `git worktree list --porcelain`; the `worktree <path>` entry whose `branch` line is `refs/heads/<BRANCH>` → `REPO_DIR` = that path.
   b. **The current checkout:** `git rev-parse --abbrev-ref HEAD` equals `BRANCH` and the cwd's repo is `REPO` → `REPO_DIR` = `git rev-parse --show-toplevel`.
   c. **`CHECKPR_REPO_ROOTS`** (colon-separated dirs; check with `printenv CHECKPR_REPO_ROOTS`): for each root, `find <root> -maxdepth 3 -name .git` lists clones; a clone whose `git -C <clone> remote get-url origin` names `REPO` (`github.com:<REPO>` or `github.com/<REPO>`, optional `.git`, case-insensitive) and whose `git -C <clone> worktree list --porcelain` has an entry on `refs/heads/<BRANCH>` → `REPO_DIR` = that entry's path.
   d. Otherwise `REPO_DIR` = `""` → **report-only** (no fixes; diagnosis and feedback count still run).

3. **Wait for CI** (zero tokens — the script waits up to ~2 min for the expected checks on `HEAD_SHA` to register: the base branch's required checks, else every GitHub Actions run, else any check; then it blocks until every check completes and prints one word). It outlasts the Bash foreground timeout: launch it with `run_in_background: true` and wait for its completion notification; never poll its output:

   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh wait <REPO> <PR> <HEAD_SHA>
   ```

   Prints `pass` (every check passed, skipped, or neutral), `fail` (any check failed or was cancelled), `pending` (required checks never registered; stderr names them) or `none` (no checks ever registered; treat as `pass`). Covers GitHub Actions and external providers alike. One finished check is not green CI: only `pass` or `none` is.

4. **Count open review feedback** (zero tokens — after CI result is known, before any work begins). Bots and humans both count:

   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh feedback <REPO> <PR>
   ```

   Prints `FEEDBACK_COUNT` = unresolved review threads + `CHANGES_REQUESTED` reviews + bot inline comments with no reply from us (`gh api repos/<o>/<r>/pulls/<n>/comments`, catches `unblocked[bot]`) + Claude PR review bot verdict comments (it posts `## ✅ Approved`, `## 💬 Approved with comments`, … as an issue comment, not a review; step 3 already waited for its check). Each reviewer counts once, by their latest approve / request-changes decision. Exit 1 means a `gh` call failed: report it and stop, never read it as 0. Other summary-only bot comments don't count, so green PRs stay zero-token; `pr-feedback` still reads review bodies and general comments once it runs.

5. **Gate on CI result:**
   - `fail` → CI fix (step 6).
   - `pending` → step 9: report the missing checks under **Needs you**; never "ready for merge".
   - `pass`/`none` with `FEEDBACK_COUNT` == 0 → go to step 9 for the one-line "ready for merge" summary. No PR comment needed.
   - `pass`/`none` with `FEEDBACK_COUNT` > 0 → skip to step 7.

6. **CI fix** — one diagnosis, then up to three fix attempts on a model ladder. `REPO_DIR` empty → run 6a only, then go to the report with the diagnosis.

   **6a. Diagnose** (`Agent`, `subagent_type: "general-purpose"`, `model: "haiku"`, description `"Diagnose CI for PR <PR>"`). Prompt:

   > Diagnose the failing CI checks of PR <PR> in `<REPO>` (head `<HEAD_SHA>`). Never read a full log. Run each command as its own plain call.
   > 1. `bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh failed <REPO> <PR>` — one JSON line per failing check: `name`, `link`, `workflow`, `runId` (set when it is a GitHub Actions run).
   > 2. `gh pr diff <PR> --repo <REPO> --name-only` — the files this PR changes.
   > 3. Each check with a `runId`: `gh run view <runId> --repo <REPO> --log-failed | grep -iE 'error|fail|✕|✗|×|panic|exception|warning' | tail -80`; add `| tail -150` of the unfiltered `--log-failed` only when the grep shows no cause. Find the failing step's command in the log or in the workflow file under `.github/workflows/`.
   > 4. Each check without a `runId` (external provider): `gh api repos/<REPO>/commits/<HEAD_SHA>/check-runs --jq '.check_runs[] | select(.name == "<name>") | {output: .output, url: .details_url}'`, plus `gh api <output.annotations_url>` when `output.annotations_count` > 0; for a plain commit status use `gh api repos/<REPO>/commits/<HEAD_SHA>/statuses --jq '.[] | select(.context == "<name>") | {state, description, target_url}'`. Report the `link` when nothing more is readable.
   > Classify each failure: `kind` = `lint`|`format`|`typecheck`|`build`|`test`|`other`; `fixable` when the cause plausibly sits in the PR's diff (an error in a changed file, or a test exercising changed code), else `reportable` (flaky, infra, missing secrets, timeout, external service down, unrelated to the diff).
   > Return JSON only: `{ "fixable": [{ "check", "kind", "command", "errors": [...], "files": [...] }], "reportable": [{ "check", "kind", "reason", "message", "link" }] }` (`command` = the failing command when visible, else null).

   `fixable` empty → `outcome = reportable-only`; go to step 9.

   **6b. Pick the tier.** Before every attempt, record the failure signature, pasting the diagnosis JSON:

   ```bash
   bash ${CLAUDE_PLUGIN_ROOT}/skills/check-pr/ci.sh sig <REPO> <PR> <<'EOF'
   <diagnosis JSON>
   EOF
   ```

   `new` → tier 1; `seen <n>` → tier n+1. Signatures persist across `check-pr` runs, so an `sdlc` round that hits the same failure again starts higher instead of looping.

   | Tier | Fixer model | Also given |
   |------|-------------|------------|
   | 1 | `sonnet` | — |
   | 2 | `sonnet` | the previous attempt's `remainingErrors`, or the new diagnosis when this run re-diagnosed |
   | 3 | `opus` | the same as tier 2 |
   | 4+ | none | `outcome = needs-you`: no fix; report the diagnosis and every attempt's `remainingErrors` under **Needs you**, go to step 9 |

   **6c. Fix** (`Agent`, `subagent_type: "general-purpose"`, `model` per the tier, description `"Fix CI for PR <PR> (tier <t>)"`). Prompt with `REPO_DIR`, `BRANCH`, the `fixable` list, the tier's extras, and:

   > Fix these CI failures on the checkout at `<REPO_DIR>` (branch `<BRANCH>`), then verify locally before pushing. First `git -C <REPO_DIR> fetch origin <BRANCH>`; if `git -C <REPO_DIR> rev-parse HEAD` ≠ `git -C <REPO_DIR> rev-parse origin/<BRANCH>`, stop and return `outcome: "preempted"` (someone pushed meanwhile). Note `git -C <REPO_DIR> status --porcelain` now, so you can tell your files from ones already there.
   > Find how this project runs its checks: the failing job's workflow under `<REPO_DIR>/.github/workflows/` (or the provider's config) and the step commands in the diagnosis, then the repo's docs and manifests (AGENTS.md, CLAUDE.md, CONTRIBUTING, README, Makefile, justfile, Taskfile, package.json scripts, pyproject/tox/noxfile, Cargo.toml, go.mod, Gradle/Maven, …). Run commands against `<REPO_DIR>` with `-C`/`--prefix`/`--manifest-path`-style flags, not `cd`, where the tool allows.
   > Fix every `fixable` failure, tests included. Prefer the project's own formatter/autofixer on only the failing files, then edit by hand what remains. Hard rules: never delete, skip, or weaken tests or assertions; never disable lint rules or add ignore/suppress comments; never loosen types (`any`, casts) just to pass; never edit CI config to bypass a check.
   > Then re-run every check CI runs that can run locally, not only the ones that failed (a partial re-run lets a different failure through to CI; a format script that rewrites files is not a gate, run its check mode). Leave out a suite that the repo's `CLAUDE.md`, `AGENTS.md` or `CONTRIBUTING*` says to hold off on: from that suite run only the tests that failed in CI. List it, and the ones that cannot run locally (secrets, services, other OS), in `notRunLocally`. All green → `git -C <REPO_DIR> add <edited files>` (never `-A`), commit with `git -C <REPO_DIR> commit -F -` and the message `[<KEY>] Fix CI check failures` (no key → the repo's own convention, see `commit-messages`), `git -C <REPO_DIR> push origin HEAD:<BRANCH>`, return `outcome: "success"`. Anything still red → `git -C <REPO_DIR> checkout -- <files you edited>` for only the files that were clean in your porcelain note (leave files that were already modified as they are, and name them in `remainingErrors`), remove only files you created (`git -C <REPO_DIR> clean -f -- <those files>`), return `outcome: "failed"` with `remainingErrors`.
   > Return JSON only: `{ "outcome": "success"|"failed"|"preempted", "filesModified": [...], "summary": "...", "notRunLocally": [...], "remainingErrors": [...] }`.

   `failed` → back to 6b with the same diagnosis (its signature now reads `seen`, so the next tier runs). `success` → when `BRANCH` holds a ticket key, `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <REPO_DIR> <base> refresh <KEY>` (the kit's own fix keeps the self-review verdict current; a base merge alone still reads `same`; exit 3 means an earlier `check` said `changed`: re-run `implement` step 8.5 and `record` instead), then step 7. `preempted` → step 7.

7. **Review feedback** (only if `FEEDBACK_COUNT` > 0):
   - `REPO_DIR` empty, or its branch ≠ `BRANCH` → **report-only**: note the open feedback count and tell the user to run `/pr-feedback <PR>` from a checkout of the branch.
   - Otherwise `git -C <REPO_DIR> pull --ff-only` (picks up a step 6 push), then invoke the **`pr-feedback`** skill with the PR URL and `--dir <REPO_DIR>`. It gates at its verdict table (interactive) or applies `valid`/`partial` (unattended), then implements, pushes, and replies.

   It returns `applied` (id, file:line, change), `skipped` (id, file:line, verdict, reason), `checks`, and `pushed`.

8. **Verify CI once** — only if step 6 (`outcome = success`) or step 7 (`pushed` ≠ `no`) pushed anything. Re-read the **new** head sha (the step 1 `gh pr view` call) and run `ci.sh wait <REPO> <PR> <NEW_HEAD_SHA>` exactly **once** (in the background, as in step 3) — single verification, no retry.

9. **Report** (post one PR comment when there is something to report — CI was red, or review feedback was evaluated):

    PR comment body should include:
    - What CI work was done (files changed + one-line summary, tiers tried), or "no fixable errors found" for `reportable-only`, or the leftover errors for `needs-you`
    - Whether CI is now green
    - Review feedback: what was applied (file paths), what was skipped (reasons)
    - Reportable failures: check, kind, reason, link
    - Next steps if CI is still red or only reportable failures remain

    ```bash
    gh pr comment ${PR} --repo ${REPO} --body-file - <<'EOF'
    <body>
    EOF
    ```
    The quoted heredoc keeps backticks and `$` in the markdown from running as shell.

    Then summarize the same information in-conversation and **quit**.

    When CI ended green (`pass`/`none`) and no review feedback remains open, end the summary with one line: "PR <PR> is ready for merge." Never merge the PR yourself. "Ready for merge" covers CI and feedback only: it meets no other condition of the user's asks (a review, a deep review of a release PR); `asks.sh check merge <REPO>#<PR> --sha <HEAD_SHA>` decides, and its unmet conditions go in the summary.

