# The pass (phase 3.5, factory run only)

Plain `/sdlc` skips this. In a factory run, once phase 3 has a PR:

1. `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh at-the-pass <KEY>`.
2. End your turn with exactly one line and nothing else (`base` = the PR's base branch):
   ```
   AT-THE-PASS: {"key":"<KEY>","pr":"<url>","wt":"<WT>","base":"<base>"}
   ```
   The chef has the expediter (`expo`) check the PR against the ticket with a fresh read, then resumes you.

**Resume** (the chef's message): run `pr-feedback <url>` once. In a factory run it takes the expediter's findings as items next to any open PR feedback, verifies each like any other, and applies or skips it. Then phase 4. Record the expediter's items in the handoff's `expo` block and in `findings`.
