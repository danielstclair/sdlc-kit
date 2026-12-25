# Review mode

Entered when a caller hands over review items that passed its gate: `pr-feedback`, or `review --fix`. `DIR` and `<base>` are the ones the caller hands over, else the cwd's checkout and the PR's base (no PR: the short name of `origin/HEAD`, without `origin/`).
- First, with a PR: `git -C <DIR> branch --show-current` must equal its `headRefName`, `git -C <DIR> merge-base --is-ancestor <headRefOid> HEAD` must pass (behind → `git -C <DIR> pull --ff-only` first; commits not pushed yet are fine), and `git -C <DIR> status --porcelain -- ':(top,exclude).sdlc'` must be empty apart from any repro tests `pr-feedback` left and untracked system files such as `.DS_Store`. Otherwise stop and report: the fixes are made and committed in this checkout.
- Skip steps 1.3, 2–5. No plan gate — the caller's table was the gate. Ticket key = first `[A-Z]+-\d+` in the branch name.
- Steps 6–7 as normal.
- Step 8 per item: a bug item with a repro test uses it as the failing test; other bug items get a new failing test; rename/refactor/style items need no new test.
- Step 9: run `deliver` step 3's local checks (test + lint + typecheck), not just the suite. Fix until green.
- A fix users will notice follows the repo's changelog convention: read its `CONTRIBUTING*` and, in `.claude/release.json`, `version.fragments`. Where it keeps fragments, add to this branch's own fragment and never edit the changelog itself.
- Step 10: no confirmation — commit `[KEY] address PR review feedback` with a body listing the items addressed, then `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> refresh <KEY>` (the kit's own fix keeps the self-review verdict current). Skip the `/deliver` offer; return to the caller.
