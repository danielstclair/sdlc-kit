---
name: implement
description: "Take a ticket to a local commit: fetch it, branch, gated plan, TDD (failing test → code → regression), evidence-backed self-review, black-box proof, commit. --worktree does it in a fresh worktree with deps and env set up."
argument-hint: "[KEY] [--worktree [repo-path]] [--no-prove]"
when_to_use:
  - implement a jira ticket
  - implement TICKET-123
  - start work on a ticket
  - pick up a jira ticket
  - /implement
---

# Implement a Ticket

On Codex, follow the [Codex runtime notes](../codex.md) for tool calls and skill paths.

End-to-end workflow: a local `LOCAL-<n>` file ticket or a Jira, Linear, GitHub or Sous ticket → branch → plan → TDD implementation → local commit → offer `/deliver`.

**Arguments:** `$ARGUMENTS` — either:
- `[KEY] [--worktree [repo-path]] [--no-prove]` → **ticket mode** (all steps; with `--worktree`, see **Worktree mode**; `--no-prove` skips step 9.6). `KEY` is a Jira, Linear or Sous key (`[A-Z]+-\d+`, e.g. `EXAMPLE-1234`), `LOCAL-<n>` for a file ticket in `.sdlc/tickets`, or `GH-<n>` for a GitHub issue, or
- a failure diagnosis handed over by `deliver` → **fix mode** (see below), or
- approved review items handed over by `pr-feedback` → **review mode** (see below).

Runs in one checkout, `DIR`: the worktree from **Worktree mode**, else the cwd's repo. It does not map a ticket to a repo or clone anything. Never rely on `cd` (a subagent's cwd resets between calls): use each tool's own dir flag (`git -C <DIR>`, `npm --prefix`, `pnpm -C`, `yarn --cwd`, `make -C`, `go -C`, `cargo --manifest-path`, `uv --directory`, `./gradlew -p`, `mvn -f`), absolute paths, or a `(cd <DIR> && …)` subshell when a tool has none.

Two hard human gates: **plan approval** (before any code) and **commit confirmation** (before any commit). Pushing belongs to `deliver`. See **Unattended** for what replaces them in an `sdlc` run.

## Fix mode

Entered when `deliver` hands over a diagnosis of red local checks. The work is already on its feature branch, possibly with uncommitted changes.
- Skip steps 1.3 (clean tree), 2–4 (ticket, status, branch). Ticket key = first `[A-Z]+-\d+` in the branch name; call `fetch-ticket` only when a fix depends on acceptance criteria.
- Step 5: a short fix plan covering each diagnosed failure — still a hard gate.
- Steps 6–9 as normal. Skip step 10: return to `/deliver` once the suite is green.

## Review mode

Entered when `pr-feedback` hands over review items the user already approved at its verdict gate. The work is on the PR's head branch with a clean tree (apart from any repro tests `pr-feedback` left).
- Skip steps 1.3, 2–5. No plan gate — the verdict table was the gate. Ticket key = first `[A-Z]+-\d+` in the branch name. `DIR` and `<base>` are the ones `pr-feedback` hands over.
- Steps 6–7 as normal.
- Step 8 per item: a bug item with a repro test uses it as the failing test; other bug items get a new failing test; rename/refactor/style items need no new test.
- Step 9: run `deliver` step 3's local checks (test + lint + typecheck), not just the suite. Fix until green.
- Step 10: no confirmation — commit `[KEY] address PR review feedback` with a body listing the items addressed, then `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> refresh <KEY>` (the kit's own fix keeps the self-review verdict current). Skip the `/deliver` offer; return to `pr-feedback`.

## Worktree mode

`--worktree` runs ticket mode in an isolated worktree at `<MAIN>/.claude/worktrees/<KEY>`, with the app's local setup done first. The worktree stays after `deliver` so check-pr fixes and later review rounds land in it. Run W1–W3 after step 1.1, then continue at step 2 with `DIR` = `WT`: skip steps 1.2 and 1.3 (`WT` is a verified, clean work tree; the caller's cwd may be outside the repo) and step 4 (the branch exists). The key is required: no branch-name fallback, since the cwd's branch is not the ticket's. Return `WT` and the confirmed base to the caller.

Never use `EnterWorktree` (inside a subagent it refuses, or targets the parent session's repo).

### W1. Preflight

1. `MAIN` = the repo path after `--worktree`, else `git rev-parse --show-toplevel`. `git -C <MAIN> rev-parse --is-inside-work-tree` fails → stop; ask for the repo path.
2. Base branch = `git -C <MAIN> symbolic-ref refs/remotes/origin/HEAD` (short name). Confirm it (AskUserQuestion: "Base branch for <KEY>?" `<detected>` / other).
3. `git -C <MAIN> fetch origin`.
4. Prune finished worktrees: for each `git -C <MAIN> worktree list --porcelain` entry under `<MAIN>/.claude/worktrees/`, look up its branch's PR (`gh pr list --repo <org/name> --head <branch> --state all --json state --jq '.[0].state'`). `MERGED` → `git -C <MAIN> worktree remove <path>` then `git -C <MAIN> branch -D <branch>`. `CLOSED` → the same only when `git -C <MAIN> log --oneline <branch> --not --remotes` prints nothing; otherwise it holds unpushed work: list it in the report and keep it. A dirty tree refuses removal: list it in the report and keep it. A `locked` entry whose reason names a pid: `ps -p <pid>` finds nothing → `git -C <MAIN> worktree unlock <path>` first; a live pid → keep it.

### W2. Create the worktree

`WT` = `<MAIN>/.claude/worktrees/<KEY>`.

- `WT` already exists (an earlier run of this ticket): if it is locked by a dead pid (`ps -p <pid>` finds nothing), `git -C <MAIN> worktree unlock <WT>`; a live pid → stop, another session owns it. Reuse it as is: its uncommitted changes are that earlier run's work on this ticket, so keep and build on them.
- Branch `<KEY>` exists → `git -C <MAIN> worktree add <WT> <KEY>`.
- Otherwise → `git -C <MAIN> worktree add --no-track -b <KEY> <WT> origin/<base>`.

Done when `git -C <WT> rev-parse --abbrev-ref HEAD` prints `<KEY>`.

### W3. App setup

1. If the repo's `AGENTS.md`, `CLAUDE.md` or `CONTRIBUTING*` has a worktree or dev setup section, use exactly those steps (rewritten with dir flags/absolute paths).
2. Otherwise build the list from the repo. Run it every time, even for non-code changes, since git hooks need the deps.
   - **Deps** (each tracked lockfile: `package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lock(b)`, `uv.lock`, `poetry.lock`, `Gemfile.lock`, `go.mod`, `Cargo.lock`; a workspace's root lockfile only; `<dir>` = its folder relative to the repo root): `bash ${CLAUDE_PLUGIN_ROOT}/skills/implement/setup-deps.sh <MAIN>/<dir> <WT>/<dir>`. Non-npm lockfiles get the ecosystem's frozen install (pnpm/yarn/bun with the `.nvmrc` node when one exists); an unknown one prints an OK skip line. For `package-lock.json` the script puts the `.nvmrc` node first on PATH, then clones `node_modules` from main when the lockfiles match, else bun install + `relink-npm-layout.mjs` (npm's exact layout, dependency install scripts the npm way), else `npm ci`, falling back on its own. Exit 2 = a gap in the repo's LavaMoat `allowScripts` policy (npm fails identically): report it and stop. Never probe for bun, and never call node/npm by an nvm path yourself (npm's `#!/usr/bin/env node` shebang runs whatever node PATH has).
   - **Env files**: plain `git worktree add` ignores `.worktreeinclude`, so this step does its job. `<MAIN>/.worktreeinclude` exists → copy exactly the gitignored files it matches (gitignore syntax, the same file Claude Code's own worktrees honor), listed by `comm -12 <(git -C <MAIN> ls-files -oi --exclude-from=<MAIN>/.worktreeinclude | sort) <(git -C <MAIN> ls-files -oi --exclude-standard | sort)`; `mkdir -p` + `cp` each to the same relative path under `<WT>`. No `.worktreeinclude` → Glob `<MAIN>/**/.env*` (skip dependency dirs) and `cp` each gitignored one the same way. Do the copy yourself; never hand it back to the user to run.
   - **Sample files**: for each tracked `*.sample` in the repo (e.g. `env.json.sample`; Glob `<WT>/**/*.sample`, skip dependency dirs like `node_modules`, `vendor`, `.venv`) whose target (the name without `.sample`) is missing in `<WT>` and in `<MAIN>`, `cp` the sample to the target. CI does the same; without it typecheck fails on e.g. `Cannot find module '../../env.json'`. A target that exists in `<MAIN>` but is gitignored is copied by **Env files** instead.
   - docker-compose services: leave them — the main checkout's containers are shared.

Confirm the setup list once (AskUserQuestion: "Run this setup?" run / skip), run it. Done when every step exits 0.

## Steps

Follow in order. Do not skip steps. Stop and surface the problem whenever a precondition fails — do not paper over it.

### 1. Preflight

1. Ticket key = the first argument when it matches `[A-Z]+-\d+` (this includes `LOCAL-<n>`) or `GH-\d+`, else (not in **Worktree mode**) the first such key in `git branch --show-current`. Neither → stop and ask for a key.
2. Confirm you are inside a git repo: `git rev-parse --is-inside-work-tree`. If not, stop — tell the user to `cd` into the target repo.
3. Check for a clean working tree: `git status --porcelain -- ':(top,exclude).sdlc'` (file tickets under `.sdlc/` are not work). If dirty, **stop**, show `git status`, and let the user decide (stash / commit / abort). Do not proceed on a dirty tree.

### 2–3. Fetch the ticket and set status

Apply the **`fetch-ticket`** skill with the key and `--start`. It distills the ticket and moves a not-started ticket to In Progress.

### 4. Branch

1. Detect the repo's default base branch: `git symbolic-ref refs/remotes/origin/HEAD` (strip to short name). Some repos use `dev` or `develop`, others `main`/`master`.
2. Confirm the base branch (AskUserQuestion: "Base branch?" `<detected>` / other) before branching.
3. Branch name = the bare ticket key (e.g. `EXAMPLE-1234`).
   - If the branch already exists locally: `git checkout EXAMPLE-1234`.
   - Otherwise: update base (`git fetch`), then `git checkout -b EXAMPLE-1234 origin/<base>`.

### 5. Plan — HARD GATE

Build an implementation plan from the ticket. Apply the `plan` step per [`builtin.md`](builtin.md) (configured skill, else `superpowers:writing-plans` when it is in the session's skill list, else the builtin plan) for structure, skipping any plan-file save and execution handoff: the plan goes through ExitPlanMode below and this skill does the execution. Include an **Interface** section: each file to create or change, with the exported names and signatures (functions, component props, endpoints) the tests will call. Start from the ticket's `## Interface` section when it has one. End the section with a `Seams:` line: the public boundary the tests will call (ideally one, the highest that still observes the AC behavior), with a one-line note on what it catches and what it misses. Tests go only through the Interface at these seams, never against internals. A `T#`'s test file may be the seam's test file. Step 8's test author sees only this section of the plan.
- Plan approval below is also the seam confirmation a `tdd` skill asks for; do not ask again.
- Ask clarifying questions on **both** the feature behaviour and the **test approach** (what gets tested, at what level) before finalizing.
- Present the plan via **ExitPlanMode** and wait for approval. Do not write any code until the plan is approved.

### 6. Test command discovery

Determine how to run tests (and lint/typecheck/build, which `deliver` reuses) for this repo, first match wins:
1. Repo agent docs: `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING*`.
2. CI workflow steps (`.github/workflows/*`, `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile`): copy the commands CI runs.
3. Manifests:
   - `package.json` scripts, run with the lockfile's manager: `package-lock.json` → npm, `pnpm-lock.yaml` → pnpm, `yarn.lock` → yarn, `bun.lockb`/`bun.lock` → bun
   - `Makefile` / `justfile` / `Taskfile.yml` → their `test` / `lint` / `check` targets
   - `pyproject.toml` / `tox.ini` / `noxfile.py` → `pytest` via `uv run`, `poetry run`, `tox` or `nox` (whichever the repo uses)
   - `Cargo.toml` → `cargo test`; `go.mod` → `go test ./...`
   - `build.gradle(.kts)` → `./gradlew test`; `pom.xml` → `./mvnw test` (or `mvn test`)
   - `*.sln` / `*.csproj` → `dotnet test`; `Gemfile` → `bundle exec rspec` / `rake test`; `mix.exs` → `mix test`; `Package.swift` → `swift test`; `composer.json` → its `test` script or `vendor/bin/phpunit`
   - `*.xcodeproj` / `*.xcworkspace` → `xcodebuild test` or the repo's `fastlane` lane
4. Confirm the resolved command once (AskUserQuestion: "Test command?" `<resolved>` / other) before running it.

### 7. Baseline tests

Skip when the base branch's latest CI run of the unit-test workflow is green (`gh run list --repo <org/name> --branch <base> --workflow <unit-test workflow> -L1 --json conclusion`); the fresh branch is identical to it. Judge only test/build workflows: a red notification or deploy job (e.g. Slack notify) says nothing about the suite. No clear unit-test workflow → run the local baseline; that is the safe default. Otherwise run the test command to establish a baseline. If the suite is **already red** before you touch anything, stop and surface the failures — do not start implementing on a broken baseline.

### 8. Implement (TDD)

Apply the `tdd` step per [`builtin.md`](builtin.md) (configured skill, else `mattpocock-skills:tdd` when it is in the session's skill list, else the builtin TDD loop). In this loop run only the tests related to the files you touch (Jest: `--findRelatedTests <files>`; pytest: the test paths or `-k`; Go: `go test ./<pkg>`; Cargo: `cargo test <name>`; Gradle: `--tests <pattern>`); the full suite waits for step 9.

Every test that covers a `T#` carries the ID in its name (e.g. `it('T2 rejects an expired token', …)`). `deliver` step 3 traces T#s by that name.

**Ticket mode** — tests come from someone who hasn't seen your plan, so they check the AC rather than your design:
1. **Test author.** Spawn a subagent (`subagent_type: "general-purpose"`, `model: "sonnet"`, description `"Write AC tests for <KEY>"`). Give it only: the ACs and every non-manual `T#` verbatim, the test command, and the plan's **Interface** section with its `Seams:` line (step 5). Not the rest of the plan. It tests only through the Interface at those seams. It reads existing tests near those files for conventions, writes one test per `T#`, runs them, and confirms each fails because the behavior is missing (not a typo or bad import of an existing module). It returns the test paths and the red output.
2. **Implement** the minimum to make them pass. Do not edit or loosen the author's tests to get green.
3. A test you believe is wrong: if it contradicts its AC, stop and ask (AskUserQuestion: "T<n> contradicts AC<m>: <how>" fix the test / fix the AC in the ticket / abort) — the ticket is ambiguous. If it only assumed a different interface, adapt the test without changing what it asserts, and list it in the commit body.
4. Refactor while green.

**Fix mode:** write a failing test that encodes the diagnosed failure, then implement, then refactor.

For Jest repos with SWC (next/jest): import only types from `@jest/globals`; a value import there breaks `jest.mock` hoisting. Run tests as `npm --prefix <app dir> test -- --runTestsByPath <paths>` (or the repo's package manager equivalent).

Match existing code conventions in the repo (naming, structure, idioms of the surrounding files).

**Every feature ships with an automated test.** A testless commit is **blocked by default**. An AC whose `Verified by` is only `manual` needs no test: list its `T#`s under **Manual checks** for the PR body. For any other AC you believe cannot be tested (e.g. pure config, generated code), state *why* and get an explicit OK (AskUserQuestion: "AC<n> has no automated test because <why>. Continue?" continue / abort) before going on without one.

### 9. Regression

Run the **full** test suite. Fix any regressions until green. Do not proceed to commit with a red suite. Record the commit/tree it ran green on; `deliver` step 3 reuses that result.

### 9.5. Self-review

Ticket mode only (fix and review modes skip it). Catches what PR bots would flag, before the PR exists. Two axes, kept apart so one cannot mask the other (a spec and standards split; a configured `skills.review` skill replaces this step's reviewers, per [`builtin.md`](builtin.md), and absent means the two reviewers below).

1. **Reviewers.** Spawn two fresh subagents in parallel, in one message (`subagent_type: "general-purpose"`, descriptions `"Spec review <KEY>"` and `"Standards review <KEY>"`). Give each only `DIR`, the base branch and its axis brief below — not your plan or reasoning, so its read isn't anchored on yours. Each reviews `git -C <DIR> diff origin/<base>` plus untracked files, reading surrounding code as needed.
   - **Spec** (also given the ACs and `T#`s verbatim): an AC missing or only partly met; behavior nobody asked for; implemented but wrong — wrong logic, unhandled edge cases (null/empty/async/error paths), broken callers of changed functions, tests that pass without exercising the behavior.
   - **Standards** (also given the paths of the repo's standards docs: `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING*`, `CODING_STANDARDS*`, and any `docs/` file on how code is written): breaches of a documented rule; code that shouldn't exist — re-implements a helper/util/type already in the repo (name it, with path), stdlib or an installed dependency already covers it, dead code, scaffolding nothing uses; and the Fowler smell baseline (_Refactoring_ ch.3) as judgement calls: Mysterious Name, Duplicated Code, Feature Envy, Data Clumps, Primitive Obsession, Repeated Switches, Shotgun Surgery, Divergent Change, Speculative Generality, Message Chains, Middle Man, Refused Bequest. A documented repo rule overrides a smell.

   Both skip anything lint or the type checker enforces. Every finding carries **evidence**: a failing test (path + command), a repro command, or a cited `standard-file:rule`. No evidence, no finding. Each returns its axis heading (`## Spec` / `## Standards`) and one line per finding, `file:line — problem — fix — evidence`, or `none`.
2. **Verify.** Re-run each test or repro command; drop findings that don't reproduce. Check each cited rule says what the finding claims. Apply the rest: a Spec finding gets a failing test first (the reviewer's test when it fails; step 8 rules); a Standards finding is a deletion, a swap to the existing helper, or the rule's fix. Keep the two reports separate; never merge or rerank across axes.
3. Anything applied → rerun step 9. One review pass only; do not re-review the fixes.
4. In the step 10 commit body, list applied findings one line each under `Spec:` and `Standards:`; mention dropped ones in the preview.
5. Right after step 10 commits, pin the verdict to the diff it covers: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> record <KEY>`. The id survives merging the base in, so `deliver` and `check-pr` re-run this step after a merge only when the branch's own diff changed.

### 9.6. Prove

Ticket mode only; `--no-prove` skips it (say so in the step 10 preview). Load `sdlc-kit:prove-it` (Skill tool) with `<KEY> --base <base>` against `DIR`. It spawns a fresh black-box prover and ends with a `PROVE-IT:` line.
1. `pass: true` → go on. `pass: null` → go on; carry the reason into the step 10 preview.
2. `pass: false` → one fix round: each finding gets a failing test first (step 8 rules; the finding's repro is the spec), then the fix, then rerun step 9 and this step once. Still `false` → stop and report the findings and evidence dir; nothing is committed.
3. Right after step 10 commits, pin the proof to its diff: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> record <KEY> proof` (`pass: null` included, so `deliver` knows it ran).
4. In the step 10 commit body, add `Proof: <strategy> — <pass|null: reason>`.

### 10. Commit — confirmation gate

Only after the full suite is green:
1. Show the diff (`git diff` / `git status`) and the proposed commit message.
2. Format the message per the **`commit-messages`** skill: subject `[EXAMPLE-1234] <summary>`, all lines ≤ 80 chars, blank line before any body.
3. Commit on confirmation (AskUserQuestion: "Commit?" commit / edit message / abort).
4. Ask (AskUserQuestion: "Run /deliver (push, PR, CI watch)?" yes / no). On a yes, invoke it; otherwise stop here.

## Notes

- Reuse sibling skills as lenses; do not duplicate their rules: `fetch-ticket`, `commit-messages`, and the `plan` and `tdd` steps of [`builtin.md`](builtin.md). No other plugin is required.
- Honor the two hard gates (plan approval, commit confirmation) even if the user seems in a hurry.
- Keep the main context lean — distill ticket payloads rather than pasting them whole.

## Unattended

Unattended = inside an [unattended run](../sdlc/SKILL.md#unattended-runs) past its gate. Inside such a run every gate above has one fixed answer; never ask:
- Step 4.2 and W1.2: base branch = `origin/HEAD`.
- W3: run the setup list as built.
- Step 5: plan from the ticket's ACs, `T#`s and `## Interface`; derive `Seams:` from the ticket's `## Interface`; no ExitPlanMode, no clarifying questions.
- Steps 5 and 8: resolve the skill for the step per [`builtin.md`](builtin.md) with no question; a named skill missing from the session falls back to the builtin.
- Step 6: use the resolved test command.
- Step 8.3: a test that contradicts its AC → hard stop (ticket ambiguous).
- Step 8 testless: manual-only ACs go under Manual checks (the approval at the run's gate covers them). Any other AC with no possible automated test → hard stop.
- Step 9.5: a configured `skills.review` skill asks nothing and returns its findings as `file:line — problem — fix — evidence`, which step 9.5's verify step then checks; no configured skill → the two reviewers.
- Step 9.6: prove-it runs under its own `## Unattended` section; a second `pass: false` → hard stop with the findings and evidence dir.
- Step 10: commit, then return to the calling run (`sdlc` or `stc-mode`) without offering `/deliver`.
- Fix mode step 5: no gate; apply the fix plan.