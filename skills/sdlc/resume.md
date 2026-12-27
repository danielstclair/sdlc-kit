# sdlc: resuming a saved run

Read from `sdlc` **Resume** when `resume.sh <KEY> <REPO>` exits 0: a saved run exists. Show its output, pick the row below, and check what that row needs still exists:

| Last `stage` | Needs | Resume at |
|-------|-------|-----------|
| `preflight`, `stopped` | — | phase 1 (the gate was never passed) |
| `implementing` | `worktree` | phase 2; `implement --worktree` reuses the worktree and its uncommitted work |
| `pr-open`, `ci`, `at-the-pass`, `fixing-review` | `pr` | phase 4 with that PR, `WT` = `worktree` |
| `failed` | — | read its `note`, then the furthest row whose need exists: `pr` → phase 4, `worktree` → phase 2, else phase 1 |
| `done` | — | nothing to resume: print the PR |

Ask once (AskUserQuestion: "<KEY> stopped at <stage>. Resume at <phase>?" resume / restart / cancel); when a need is missing, name it in the question and drop the resume option. Resume → phase 0, then the phase from the table; the approval given in the earlier run stands, so skip phase 1. Restart → a normal start (`implement --worktree` reuses any worktree and branch that exist).

`pr: unknown (no GitHub origin in REPO)` → `REPO` has no GitHub `origin`: say so and stop. `pr: unknown (gh unavailable)` means gh could not answer, so a PR may exist; never go on to a phase that can create one (2, 3) on that. Attended: say gh is unavailable (suggest `gh auth login`) and ask (AskUserQuestion: "Can't tell whether <KEY> has a PR." retry after auth / continue and create a PR / stop). Unattended: `stage.sh <stage> <KEY> --note "stopped: PR state unknown (gh unavailable); next: gh auth login, then /sdlc <KEY>"` and stop.
