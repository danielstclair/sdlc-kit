# Worktree mode

`--worktree` runs ticket mode in an isolated worktree at `<MAIN>/.claude/worktrees/<KEY>`, with the app's local setup done first. The worktree stays after `deliver` so check-pr fixes and later review rounds land in it. Run W1–W3 after step 1.1, then continue at step 2 with `DIR` = `WT`: skip steps 1.2 and 1.3 (`WT` is a verified, clean work tree; the caller's cwd may be outside the repo) and step 4 (the branch exists). The key is required: no branch-name fallback, since the cwd's branch is not the ticket's. Return `WT` and the confirmed base to the caller.

Never use `EnterWorktree` (inside a subagent it refuses, or targets the parent session's repo).

## W1. Preflight

1. `MAIN` = the repo path after `--worktree`, else `git rev-parse --show-toplevel`. `git -C <MAIN> rev-parse --is-inside-work-tree` fails → stop; ask for the repo path.
2. Base branch = `git -C <MAIN> symbolic-ref refs/remotes/origin/HEAD` (short name). Use it; ask (AskUserQuestion: "Base branch for <KEY>?") only when `origin/HEAD` is unset or the ticket names a different base.
3. `git -C <MAIN> fetch origin`.
4. Prune finished worktrees: for each `git -C <MAIN> worktree list --porcelain` entry under `<MAIN>/.claude/worktrees/`, look up its branch's PR (`gh pr list --repo <org/name> --head <branch> --state all --json state --jq '.[0].state'`). `MERGED` → `git -C <MAIN> worktree remove <path>` then `git -C <MAIN> branch -D <branch>`. `CLOSED` → the same only when `git -C <MAIN> log --oneline <branch> --not --remotes` prints nothing; otherwise it holds unpushed work: list it in the report and keep it. A dirty tree refuses removal: list it in the report and keep it. A `locked` entry whose reason names a pid: `ps -p <pid>` finds nothing → `git -C <MAIN> worktree unlock <path>` first; a live pid → keep it.

## W2. Create the worktree

`WT` = `<MAIN>/.claude/worktrees/<KEY>`.

- `WT` already exists (an earlier run of this ticket): if it is locked by a dead pid (`ps -p <pid>` finds nothing), `git -C <MAIN> worktree unlock <WT>`; a live pid → stop, another session owns it. Reuse it as is: its uncommitted changes are that earlier run's work on this ticket, so keep and build on them.
- Branch `<KEY>` exists → `git -C <MAIN> worktree add <WT> <KEY>`.
- Otherwise → `git -C <MAIN> worktree add --no-track -b <KEY> <WT> origin/<base>`.

Done when `git -C <WT> rev-parse --abbrev-ref HEAD` prints `<KEY>`. `git -C <WT> log -1 --format=%B` has the line `Checkpoint: pass 1` → after W3, go on as [Resuming](../passes.md#resuming) says.

## W3. App setup

1. If the repo's `AGENTS.md`, `CLAUDE.md` or `CONTRIBUTING*` has a worktree or dev setup section, use exactly those steps (rewritten with dir flags/absolute paths).
2. Otherwise build the list from the repo. Run it every time, even for non-code changes, since git hooks need the deps.
   - **Deps** (each tracked lockfile: `package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `bun.lock(b)`, `uv.lock`, `poetry.lock`, `Gemfile.lock`, `go.mod`, `Cargo.lock`; a workspace's root lockfile only; `<dir>` = its folder relative to the repo root): `bash ${CLAUDE_PLUGIN_ROOT}/skills/implement/setup-deps.sh <MAIN>/<dir> <WT>/<dir>`. Non-npm lockfiles get the ecosystem's frozen install (pnpm/yarn/bun with the `.nvmrc` node when one exists); an unknown one prints an OK skip line. For `package-lock.json` the script puts the `.nvmrc` node first on PATH, then clones `node_modules` from main when the lockfiles match, else bun install + `relink-npm-layout.mjs` (npm's exact layout, dependency install scripts the npm way), else `npm ci`, falling back on its own. Exit 2 = a gap in the repo's LavaMoat `allowScripts` policy (npm fails identically): report it and stop. Never probe for bun, and never call node/npm by an nvm path yourself (npm's `#!/usr/bin/env node` shebang runs whatever node PATH has).
   - **Env files**: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/config.sh <MAIN> --repo .worktree.env_files` prints `false` → the repo has none: skip this bullet and any `.env*.sample`, and never search for them. Otherwise, plain `git worktree add` ignores `.worktreeinclude`, so this step does its job. `<MAIN>/.worktreeinclude` exists → copy exactly the gitignored files it matches (gitignore syntax, the same file Claude Code's own worktrees honor), listed by `comm -12 <(git -C <MAIN> ls-files -oi --exclude-from=<MAIN>/.worktreeinclude | sort) <(git -C <MAIN> ls-files -oi --exclude-standard | sort)`; `mkdir -p` + `cp` each to the same relative path under `<WT>`. No `.worktreeinclude` → Glob `<MAIN>/**/.env*` (skip dependency dirs) and `cp` each gitignored one the same way. Do the copy yourself; never hand it back to the user to run. A refused search or copy is a hard stop, never tried another way; name `"worktree": {"env_files": false}` in `.sdlc/config.json` as the fix for a repo that needs none.
   - **Sample files**: for each tracked `*.sample` in the repo (e.g. `env.json.sample`; Glob `<WT>/**/*.sample`, skip dependency dirs like `node_modules`, `vendor`, `.venv`) whose target (the name without `.sample`) is missing in `<WT>` and in `<MAIN>`, `cp` the sample to the target. CI does the same; without it typecheck fails on e.g. `Cannot find module '../../env.json'`. A target that exists in `<MAIN>` but is gitignored is copied by **Env files** instead.
   - docker-compose services: leave them — the main checkout's containers are shared.

Confirm the setup list once (AskUserQuestion: "Run this setup?" run / skip), run it. Done when every step exits 0.
