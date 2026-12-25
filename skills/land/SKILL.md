---
name: land
description: "Review each named PR with fixes until a round finds nothing medium or higher, then merge them in stack order. Asks nothing between your request and the report."
argument-hint: "[PR…]"
when_to_use: "Only when the user explicitly asks to review and fix PRs until they are clean AND then merge them (\"/land 12 13\", \"run each PR through review --fix until nothing medium is left, then merge\"). A bare \"land PR 12\" or \"merge PR 12\" is release; a review without a merge is review; getting CI green is check-pr. Never on your own initiative."
---

# Land PRs

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Review → fix → push, until a round is clean; then check, merge, next PR. `LAND` = `${CLAUDE_PLUGIN_ROOT}/skills/land/land.sh`: it keeps the rounds, the open findings and the limits, so take its answers and never count yourself. Run it from the repo, one Bash call each.

A line `stop: <why>` from any call ends that PR: it is not merged, neither are PRs stacked on it, and the others go on.

### 1. Start

PRs = the arguments, else the current branch's PR (`gh pr view --json number`). A PR of another repo than the cwd's `origin` → leave it out and say so. Order: a PR whose base is another listed PR's branch comes after it, the rest as given.

Per PR: `bash $LAND start . <N> "<the user's words>"`. It prints `dir`, the checkout all work on this PR happens in; `"new": true` → set it up as in [implement W3](../implement/modes/worktree.md#w3-app-setup). `next` is where to go on: `review` → step 2.1, `fix` → 2.3 with the `open` findings, `push` → push as in 2.3, then 2.1, `conflict` → the `conflict: …` row in step 3, `merge` → step 3. `"dirty": true` at any `next` but `conflict` is a fix that an earlier session left half made: `git -C <dir> stash push -u -m land` first, and name the stash in the report. Any condition the user added goes into the ledger too ([Asks](../sdlc/SKILL.md#asks)).

### 2. Review until clean

One PR at a time. Before round 1 bring in the base, `bash $LAND sync <N>` and the push after it, so the clean review covers the commit the checks run on.
1. Load `sdlc-kit:review` with `standard <owner/repo#N>`, without `--fix`: a full review in round 1 whatever was reviewed before, only the new commits after that. Hand it every finding `round` left open, to check again.
2. `bash $LAND round <N> <<'EOF'` with `{"earlier": [{"id", "verdict", "evidence"}], "findings": [{"file", "line", "severity", "issue", "fix"}]}`, then `EOF`. `earlier` has a verdict (`resolved` or `open`) with its evidence for every finding that was open; `findings` has every new one with the severity the review gave it.
3. `clean` → next PR. `fix` → load `sdlc-kit:implement` in review mode for `dir` with exactly the findings it printed, then `git -C <dir> push origin HEAD:<branch>` as its own Bash call, and back to 1.

### 3. Merge

Per clean PR, in order:
1. Stacked on another PR of this run → first wait for that one, then retarget this one or leave it out as [`release`](../release/SKILL.md#unattended) says; a conflict is `sync`'s to find. Then `bash $LAND sync <N>`, then `git -C <dir> push origin HEAD:<branch>`.
2. `bash $LAND gate <N>` in the background: it runs the repo's own checks on that commit and waits for GitHub's.
3. `ready <head>` → load `sdlc-kit:release` with this PR ([one at a time](../release/SKILL.md#unattended)). Merged → `bash $LAND finish <N>`.

Anything else a call prints:

| Line | Do |
|---|---|
| `conflict: <files>` | resolve as in [`deliver`](../deliver/SKILL.md) step 2, commit, push, back to step 2 for a round. Both sides changed the same behavior in ways that can't both hold → `git -C <dir> merge --abort` and leave the PR out |
| `sync: …`, `push: …` | do that step again, then `gate` (`round` when it printed the line) |
| `retry: …` | wait a minute, then the same call again; after a third one from `start`, leave the PR out and say so |
| `merged: …` | `bash $LAND finish <N>` |
| `review: …` | back to step 2 |
| `checks: …` | only `test` failed → `bash ${CLAUDE_PLUGIN_ROOT}/skills/deliver/retest.sh sort <dir> <base> <the log it names>`: every test `alone` → `gate` once more, not twice; a `both` test is not this PR's: file it as in [`deliver`](../deliver/SKILL.md#6-ship) step 6.7 and leave the PR out. Otherwise fix the failure as `implement` review mode does, commit, push, back to step 2 |
| `ci: …` | `sdlc-kit:check-pr <N>` once, then step 2. No new commit from it → leave the PR out |

After the last merge, the rest of `release` (steps 3b to 8) runs once for all of them.

### 4. Report

`bash $LAND report`, then in plain words: what merged, what did not and why, and the low findings, which never hold a merge. For a stopped PR pass on the command the report prints: the user's ask stays open until they withdraw it, and holds a plain merge too.

## Unattended

Asking for `land` is its only gate: from step 1 on, this is an [unattended run](../sdlc/autonomous.md#unattended-runs), and so is every skill it loads. After a compaction run `bash $LAND report`, then `start` again for each PR that is neither merged nor stopped: it keeps its count and says what is next. Never lower a severity to get to clean, never `--no-review`, never switch a guard off, never `land.sh start` a stopped PR again: that is the user's call.
