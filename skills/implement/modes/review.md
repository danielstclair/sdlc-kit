# Review mode

Entered when `pr-feedback` hands over review items the user already approved at its verdict gate. The work is on the PR's head branch with a clean tree (apart from any repro tests `pr-feedback` left).
- Skip steps 1.3, 2–5. No plan gate — the verdict table was the gate. Ticket key = first `[A-Z]+-\d+` in the branch name. `DIR` and `<base>` are the ones `pr-feedback` hands over.
- Steps 6–7 as normal.
- Step 8 per item: a bug item with a repro test uses it as the failing test; other bug items get a new failing test; rename/refactor/style items need no new test.
- Step 9: run `deliver` step 3's local checks (test + lint + typecheck), not just the suite. Fix until green.
- Step 10: no confirmation — commit `[KEY] address PR review feedback` with a body listing the items addressed, then `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/patch-id.sh <DIR> <base> refresh <KEY>` (the kit's own fix keeps the self-review verdict current). Skip the `/deliver` offer; return to `pr-feedback`.
