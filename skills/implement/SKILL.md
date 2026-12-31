---
name: implement
description: "Take a ticket to a local commit: fetch it, branch, gated plan, make it work (all tests first, then all the code), make it good (evidence-backed self-review, one batch of fixes, full suite), black-box proof, commit. --worktree does it in a fresh worktree with deps and env set up."
argument-hint: "[KEY] [--worktree [repo-path]] [--no-prove]"
when_to_use:
  - implement a jira ticket
  - implement TICKET-123
  - start work on a ticket
  - pick up a jira ticket
  - /implement
---

# Implement a Ticket

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

End-to-end workflow: a local `LOCAL-<n>` file ticket or a Jira, Linear, GitHub or Sous ticket → branch → plan → make it work → make it good → local commit → offer `/deliver`.

**Arguments:** `$ARGUMENTS` — either:
- `[KEY] [--worktree [repo-path]] [--no-prove]` → **ticket mode** (all steps; with `--worktree`, see [Modes](#modes); `--no-prove` skips step 9.6). `KEY` is a Jira, Linear or Sous key (`[A-Z]+-\d+`, e.g. `EXAMPLE-1234`), `LOCAL-<n>` for a file ticket in `.sdlc/tickets`, or `GH-<n>` for a GitHub issue, or
- a failure diagnosis handed over by `deliver` → **fix mode**, or approved review items handed over by `pr-feedback` or `review --fix`, or a list of bugs from `/sdlc chain` → **review mode** (see [Modes](#modes); ticket mode is the Steps below, and a mode file is read only when its trigger holds).

Runs in one checkout, `DIR`: the worktree from worktree mode, else the cwd's repo. It does not map a ticket to a repo or clone anything. Never rely on `cd` (a subagent's cwd resets between calls): use each tool's own dir flag (`git -C <DIR>`, `npm --prefix`, `pnpm -C`, `yarn --cwd`, `make -C`, `go -C`, `cargo --manifest-path`, `uv --directory`, `./gradlew -p`, `mvn -f`), absolute paths, or a `(cd <DIR> && …)` subshell when a tool has none.

One hard human gate: **plan approval** (before any code). Honor it even if the user seems in a hurry. Local, reversible steps (base branch, test command, commit) run without asking and show in the step 10 report. Pushing belongs to `deliver`. [`modes/unattended.md`](modes/unattended.md) says what replaces them in an `sdlc` run.

## Modes
| Mode | Trigger | Read |
|---|---|---|
| Fix | `deliver` hands over red local checks | [`modes/fix.md`](modes/fix.md) |
| Review | `pr-feedback` or `review --fix` hands over approved review items, or `/sdlc chain` a bug list | [`modes/review.md`](modes/review.md) |
| Worktree | `--worktree` | [`modes/worktree.md`](modes/worktree.md) (W1–W3, after step 1.1) |
| Unattended | inside an `sdlc` run past its gate | [`modes/unattended.md`](modes/unattended.md) (the fixed answer to every gate) |

## Steps

Follow in order. Do not skip steps. Stop and surface the problem whenever a precondition fails — do not paper over it.

### 1. Preflight

1. Ticket key = the first argument when it matches `[A-Z]+-\d+` (this includes `LOCAL-<n>`) or `GH-\d+`, else (not in worktree mode) the first such key in `git branch --show-current`. Neither → stop and ask for a key.
2. Confirm you are inside a git repo: `git rev-parse --is-inside-work-tree`. If not, stop — tell the user to `cd` into the target repo.
3. The current branch is `<KEY>` and `git log -1 --format=%B` has the line `Checkpoint: pass 1` → an earlier run finished pass 1: go on as [Resuming](passes.md#resuming) says, without this check. Otherwise check for a clean working tree: `git status --porcelain -- ':(top,exclude).sdlc'` (file tickets under `.sdlc/` are not work). If dirty, **stop**, show `git status`, and let the user decide (stash / commit / abort). Do not proceed on a dirty tree.

### 2–3. Fetch the ticket and set status

Apply the **`fetch-ticket`** skill with the key and `--start`. It distills the ticket and moves a not-started ticket to In Progress.

### 4. Branch

1. Detect the repo's default base branch: `git symbolic-ref refs/remotes/origin/HEAD` (strip to short name). Some repos use `dev` or `develop`, others `main`/`master`.
2. Use the detected base. Ask (AskUserQuestion: "Base branch?" candidates / other) only when `origin/HEAD` is unset or the ticket names a different base.
3. Branch name = the bare ticket key (e.g. `EXAMPLE-1234`).
   - If the branch already exists locally: `git checkout EXAMPLE-1234`, then look for the checkpoint as in step 1.3.
   - Otherwise: update base (`git fetch`), then `git checkout -b EXAMPLE-1234 origin/<base>`.

### 5. Plan — HARD GATE

Build an implementation plan from the ticket. Apply the `plan` step per [`builtin.md`](builtin.md) (configured skill, else `superpowers:writing-plans` when it is in the session's skill list, else the builtin plan) for structure, skipping any plan-file save and execution handoff: the plan goes through ExitPlanMode below and this skill does the execution. Include an **Interface** section: each file to create or change, with the exported names and signatures (functions, component props, endpoints) the tests will call. Start from the ticket's `## Interface` section when it has one. End the section with a `Seams:` line: the public boundary the tests will call (ideally one, the highest that still observes the AC behavior), with a one-line note on what it catches and what it misses. Tests go only through the Interface at these seams, never against internals. A `T#`'s test file may be the seam's test file. Step 8's test author sees only this section of the plan.
- Plan approval below is also the seam confirmation a `tdd` skill asks for; do not ask again.
- Ask clarifying questions on **both** the feature behaviour and the **test approach** (what gets tested, at what level) before finalizing.
- Present the plan via **ExitPlanMode** and wait for approval. Do not write any code until the plan is approved.

### 6. Test command discovery

Determine how to run tests (and lint/typecheck/build, which `deliver` reuses) for this repo per [`test-command.md`](test-command.md): one `detect-commands.sh` call. Print the resolved commands and run the test command. Ask (AskUserQuestion: "Test command?") only when discovery finds none.

### 7. Baseline tests

Skip when the base branch's latest CI run of the unit-test workflow is green (`gh run list --repo <org/name> --branch <base> --workflow <unit-test workflow> -L1 --json conclusion`); the fresh branch is identical to it. Judge only test/build workflows: a red notification or deploy job (e.g. Slack notify) says nothing about the suite. No clear unit-test workflow → run the local baseline; that is the safe default. Otherwise run the test command to establish a baseline. If the suite is **already red** before you touch anything, stop and surface the failures — do not start implementing on a broken baseline.

### 8. Implement: make it work

Read [`passes.md`](passes.md): it sets the order for this step and the next two. All tests first, then all the code, then run. The `tdd` step per [`builtin.md`](builtin.md) (configured skill, else `mattpocock-skills:tdd` when it is in the session's skill list, else the builtin) adds only its advice on good tests. Run only the tests related to the files you touch (Jest: `--findRelatedTests <files>`; pytest: the test paths or `-k`; Go: `go test ./<pkg>`; Cargo: `cargo test <name>`; Gradle: `--tests <pattern>`); the full suite waits for step 9.

Every test that covers a `T#` carries the ID in its name (e.g. `it('T2 rejects an expired token', …)`). `deliver` step 3 traces T#s by that name.

**Ticket mode** — tests come from someone who hasn't seen your plan, so they check the AC rather than your design (a [tiny](passes.md#batches) change: write them yourself):
1. **Test author.** Spawn a subagent (`subagent_type: "general-purpose"`, `model: "sonnet"`, description `"Write AC tests for <KEY>"`). Give it only: the ACs and every `T#` verbatim, except the manual ones and those only about [appearance](passes.md#mockup-check), the mockups when there are any, the test command, and the plan's **Interface** section with its `Seams:` line (step 5). Not the rest of the plan. It tests only through the Interface at those seams, and never asserts on spacing, color or layout. It reads existing tests near those files for conventions, writes one test per `T#`, runs them all once, and confirms each fails because the behavior is missing (not a typo or bad import of an existing module). It returns the test paths and the red output.
2. **Implement** every AC in one go, following the mockups and the conventions of the surrounding files (naming, structure, idioms), then run the tests, per [Batches](passes.md#batches). Do not edit or loosen the author's tests to get green. Refactoring waits for step 8.5.
3. A test you believe is wrong: if it contradicts its AC, stop and ask (AskUserQuestion: "T<n> contradicts AC<m>: <how>" fix the test / fix the AC in the ticket / abort) — the ticket is ambiguous. If it only assumed a different interface, adapt the test without changing what it asserts, and list it in the commit body.
4. **Checkpoint.** Every AC test green → commit what you have (named files only) as in step 10.1, with the body line `Checkpoint: pass 1`. Never push it: it is where pass 2 can return to, and step 10 replaces it.

**Fix mode:** write a failing test for every diagnosed failure, then fix them all, per [Batches](passes.md#batches).

For Jest repos with SWC (next/jest): import only types from `@jest/globals`; a value import there breaks `jest.mock` hoisting. Run tests as `npm --prefix <app dir> test -- --runTestsByPath <paths>` (or the repo's package manager equivalent).

**Every feature ships with an automated test.** A testless commit is **blocked by default**. An AC whose `Verified by` is only `manual` needs no test: list its `T#`s under **Manual checks** for the PR body. For an AC only about appearance, a [screenshot](passes.md#mockup-check) takes the test's place. For any other AC you believe cannot be tested (e.g. pure config, generated code), state *why* and get an explicit OK (AskUserQuestion: "AC<n> has no automated test because <why>. Continue?" continue / abort) before going on without one.

### 8.5. Self-review: make it good

Ticket mode only (fix and review modes skip it). Catches what PR bots would flag, before the PR exists. Three axes, kept apart so one cannot mask the other: the axes of [`review standard`](../review/SKILL.md#levels), so `deliver` step 4b reuses this review while the diff stays the same (a configured `skills.review` skill replaces this step's reviewers, per [`builtin.md`](builtin.md), and absent means the three reviewers below). Collect every finding before the first edit; no inspector edits `DIR`.

1. **Reviewers.** Spawn three fresh subagents in parallel, in one message (`subagent_type: "general-purpose"`, `model: "opus"`, descriptions `"Correctness review <KEY>"`, `"Spec review <KEY>"` and `"Standards review <KEY>"`). Give each only `DIR`, the base branch and its axis brief below — not your plan or reasoning, so its read isn't anchored on yours. Each reviews `git -C <DIR> diff origin/<base>` plus untracked files, reading surrounding code as needed.
   - **Correctness**: wrong logic, unhandled inputs or states, off-by-one, null paths, race conditions, swallowed errors, broken error handling, tests that would pass without the change.
   - **Spec** (also given the ACs and `T#`s verbatim, and `${CLAUDE_PLUGIN_ROOT}/skills/review/cases.md` to Read and try on the change): an AC missing or only partly met; behavior nobody asked for; implemented but wrong — wrong logic, unhandled edge cases (null/empty/async/error paths), broken callers of changed functions, tests that pass without exercising the behavior.
   - **Standards** (also given the paths of the repo's standards docs: `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING*`, `CODING_STANDARDS*`, and any `docs/` file on how code is written): breaches of a documented rule; code that shouldn't exist — re-implements a helper/util/type already in the repo (name it, with path), stdlib or an installed dependency already covers it, dead code, scaffolding nothing uses; and the Fowler smell baseline (_Refactoring_ ch.3) as judgement calls: Mysterious Name, Duplicated Code, Feature Envy, Data Clumps, Primitive Obsession, Repeated Switches, Shotgun Surgery, Divergent Change, Speculative Generality, Message Chains, Middle Man, Refused Bequest. A documented repo rule overrides a smell.

   In the same message, only when the change calls for it: the [mockup check](passes.md#mockup-check); the `accessibility` lens when markup or styles changed; the `performance` lens when an AC is about speed, or the diff adds a query, a loop over data that grows, or work on every render or request. A lens reviewer gets the full text of `${CLAUDE_PLUGIN_ROOT}/skills/review/lenses/<name>.md` and reports like Correctness; a performance finding needs a measurement, or the input size where it bites.

   All of them skip anything lint or the type checker enforces. Every finding carries **evidence**: a failing test (its full text + the command), a repro command, or a cited `standard-file:rule`. No evidence, no finding: a defect a reviewer believes is real but can't evidence goes on a last line, `unproven: file:line — problem`. Each returns its axis heading (`## Correctness` / `## Spec` / `## Standards`) and one line per finding, `file:line — severity — problem — fix — evidence`, or `none`. Severity is `high` (wrong behavior, data loss, security, outage), `medium` (likely bug or clear rule breach) or `low` (judgement call).
2. **Verify.** Re-run each test or repro command; drop findings that don't reproduce. Check each cited rule says what the finding claims, and rate any finding that came without a severity. Apply the rest as one batch, in the order of [Fixing what pass 2 found](passes.md#fixing-what-pass-2-found), which also says what may be left over: a Correctness or Spec finding gets a failing test first (the reviewer's test when it fails; step 8 rules); a Standards finding is a deletion, a swap to the existing helper, or the rule's fix. An `unproven` line is never applied: it goes in the step 10 report. Keep the three reports separate; never merge or rerank across axes.
3. One review pass only: recheck the fixes, do not review them again. Then step 9.
4. In the step 10 commit body, list applied findings one line each under `Correctness:`, `Spec:` and `Standards:` (`Mockup:` and the lens names when they ran); mention dropped ones in the report.
5. Right after step 10 commits, pin the verdict to the diff it covers: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> record <KEY>`. The id survives merging the base in, so `deliver` and `check-pr` re-run this step after a merge only when the branch's own diff changed. When the three reviewers ran and nothing changed after them (no step 9 fix, no finding applied, no `unproven` line, no 9.6 fix round), also `patch-id.sh <DIR> <base> record <KEY> reviewed`: only that id lets `deliver` step 4b reuse this review. A configured `skills.review` skill ran in place of the reviewers, or anything changed after them → no `reviewed` record, so `deliver` step 4b runs its own review.

### 9. Regression

After the last fix of step 8.5, run the **full** test suite, meaning every suite the repo's own rules ask for on a change ([`test-command.md`](test-command.md)), plus the feature's own end-to-end test when the repo wants one. Start it with `bash ${CLAUDE_PLUGIN_ROOT}/skills/deliver/full-run.sh run <DIR> "<test>"`, as in [`deliver`](../deliver/SKILL.md#3-local-checks) step 3. Fix any regressions until green. Do not proceed to commit with a red suite. Record the commit/tree it ran green on; `deliver` step 3 reuses that result.

### 9.6. Prove

Ticket mode only, and last: it proves the code that ships, so any later change means proving again. `--no-prove` skips it (say so in the step 10 report). Load `sdlc-kit:prove-it` (Skill tool) with `<KEY> --base <base>` against `DIR`. It spawns a fresh black-box prover and ends with a `PROVE-IT:` line.
1. `pass: true` → go on. `pass: null` → go on; carry the reason into the step 10 report. `unproven` not empty → a partial proof, which is no pass: go on, and name each unproven AC in the step 10 report as still to be proven.
2. `pass: false` → one fix round: each finding gets a failing test first (step 8 rules; the finding's repro is the spec), then the fix, then rerun step 9 and this step once. Still `false` → stop and report the findings and evidence dir; only the checkpoint is committed.
3. Right after step 10 commits, pin the proof to its diff: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> record <KEY> proof` (`pass: null` included, so `deliver` knows it ran).
4. In the step 10 commit body, add `Proof: <strategy> — <pass|null: reason|partial: AC<n>, … unproven>`.

### 10. Commit

Only after the full suite is green:
1. Format the message per the **`commit-messages`** skill: subject `[EXAMPLE-1234] <summary>`, all lines ≤ 80 chars, blank line before any body.
2. Commit without asking, named files only. `HEAD` is the checkpoint (`Checkpoint: pass 1` in its body) → `git -C <DIR> commit --amend -F -` with the full message, without that line, even when pass 2 changed nothing.
3. Report: `git show --stat HEAD`, the base branch and test command used, proof verdict, and one line: `Next: /deliver (push, PR, CI watch).` Do not ask.

## Notes

- Reuse sibling skills as lenses; do not duplicate their rules: `fetch-ticket`, `commit-messages`, and the `plan` and `tdd` steps of [`builtin.md`](builtin.md). No other plugin is required.
- Keep the main context lean — distill ticket payloads rather than pasting them whole.
