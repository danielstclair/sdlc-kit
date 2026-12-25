# sdlc after the gate

## Autonomous mode

After the gate, every sibling skill applies the answers under its `## Unattended` heading instead of asking: tell each one it runs inside an unattended run past its gate. No AskUserQuestion, no ExitPlanMode. Permission prompts are not gates: they still go to the human. `MAX_FIX_ATTEMPTS` (`deliver`'s red local-check restarts) and `MAX_REVIEW_ROUNDS` here bound the siblings' retries; CI fixes follow `check-pr`'s own three-tier ladder, whose failure signatures carry across rounds.

### Unattended runs

A sibling's `## Unattended` section is in its `SKILL.md`, except `implement`'s, which is in [`../implement/modes/unattended.md`](../implement/modes/unattended.md).

A run is unattended once it is past its gate in any of these forms:
- `/sdlc` after its phase 1 gate.
- A factory run: `/tmp/sdlc-guard/<KEY>.unattended` exists.
- `/sdlc chain` (or the deprecated `/stc-mode`) after its gate: `/tmp/sdlc-guard/stc-mode-<slug>.run` exists.
- `/land` from its first step: asking for it is its gate.

Inside one, every sibling skill applies its `## Unattended` section and asks nothing. When the run has no ticket key (a ticketless chain), skip a sibling's `stage.sh <stage> <KEY>` calls and treat its `patch-id.sh … check <KEY>` as `changed`.

**Stages** (for the factory dashboard and the Sous route map): run `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/stage.sh <stage> <KEY>` on entering each one. It always writes the run state to `${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/runs/<run_id>.json`, and in a factory run also records the stage for the dashboard.

| Stage | When |
|-------|------|
| `preflight` | phase 0 starts |
| `implementing` | phase 2 starts |
| `pr-open` | right after `gh pr create` (`deliver` 6) |
| `ci` | before each `ci.sh wait` (`check-pr` 3 and 8) |
| `at-the-pass` | factory run, phase 3.5 |
| `fixing-review` | before `pr-feedback` runs (`check-pr` 7) |
| `done` | phase 5 report, before printing it (the factory shows it as `reporting` until the chef has read the report) |
| `failed` | a hard stop, before its report |
| `stopped` | the user cancels (phase 1) |
