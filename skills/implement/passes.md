# Make it work, then make it good

The order of work for every change `implement` makes. It is about batching: write or collect everything first, act on it in one go, then check. Never fix, run and refine one item at a time.

This file sets the order. A `tdd` skill adds only its advice on what a good test is and where it goes; its loop, its one-slice-at-a-time rule and its ban on writing all tests first don't apply here.

| | Pass 1: make it work | Pass 2: make it good |
|---|---|---|
| Goal | every AC or approved item works | correct in the corners, clean, fast enough, UI as designed |
| Steps | [8](SKILL.md#8-implement-make-it-work) | [8.5](SKILL.md#85-self-review-make-it-good), [9](SKILL.md#9-regression), [9.6](SKILL.md#96-prove) |
| Ends with | the checkpoint commit | the full suite green on the final code, then the proof |

Ticket mode runs both. Fix and review mode use only [Batches](#batches) and [When a test may change](#when-a-test-may-change): their input is already a list of findings, so they never start the inspectors of step 8.5.

## Batches

1. List every item before the first edit. Group them by root cause, then by file.
2. Write every failing test the items need and run them once, together. Each must fail because the behavior is wrong or missing. In a compiled language, failing only because the planned code interface doesn't exist yet counts.
3. Make all the fixes. No test, browser or review runs in between.
4. Run the typecheck (none → build or lint), then the tests from 2. Fix everything red as the next batch and rerun only what was red.
5. The same test still red after three batches → stop and report it with what you tried.

Two kinds of item change this:
- **Cause unknown:** reproduce it and find the cause before it joins a batch. Never guess at several causes at once.
- **Tiny:** one AC, one file, no change to the code interface, and nothing to do with auth, payments, data migrations or deleting data. Write its test yourself, before the code, instead of spawning a test author.

## When a test may change

**A test changes only when the spec does.** The spec is the ACs, the mockups, and what the user or a human reviewer said. What an agent would prefer is never spec. Ask where a change comes from, not how big it is:

| The change comes from | Tests |
|---|---|
| The spec: spacing, color, type, layout, motion | Should still pass. One that breaks was testing appearance: fix that test. |
| The spec: labels, structure, steps, states | Update the affected tests in the same batch. |
| Refactoring, performance, cleanup | Stay untouched. One breaks → the code is wrong, not the test. |
| An existing test that asserts what an AC replaces | Update it and name the AC in the commit body. |

A crash, a wrong result, lost data or a broken caller is a defect: fix it with a failing test, even when no AC mentions it. New behavior that neither the spec nor a defect calls for is not built: name it in the report as a follow-up.

**Mockup and AC disagree:** the mockup decides how it looks, the AC what it does. That doesn't settle it → ask the user (unattended: hard stop, ticket ambiguous).

## Mockup check

Runs in step 8.5 when the change has UI and the ticket or the user gave mockups you can open as images. A link nobody here can open counts as none. None → skip it and say so in the report. Neither the `design` lens (code structure) nor `design-critic` (taste) replaces it.

One fresh subagent (`subagent_type: "general-purpose"`, `model: "opus"`, description `"Mockup check <KEY>"`) gets `DIR`, the mockups, the ACs, and how to start the app. It never edits `DIR`. It starts the app through `${CLAUDE_PLUGIN_ROOT}/skills/prove-it/prove-env.sh` (`port`, `home`, `run`), renders every screen, state and size the mockups show, and stops what it started. It returns one list, complete before anyone edits: `screen/state/size — mockup shows — build shows — screenshot`, or `none`. A line without a mockup to point at is an opinion: drop it.

**Appearance-only items** (an AC, `T#` or finding about nothing but how something looks) need no automated test. Their proof is a screenshot of the finished code, with the mockup or the old look to compare. The step 9.6 prover takes both looks (`shots/base/` and `shots/branch/` in its run folder). No prover ran (`--no-prove`, fix and review mode) → take them yourself after the last fix, into a new `${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/proofs/<KEY, else the branch with / as ->/<UTC time as YYYYMMDD-HHMMSS>/` with the same two folders. List each in the step 10 commit body as `Visual: T<n> — <screenshot path>`; `deliver`'s AC trace accepts that line in place of a test.

## Fixing what pass 2 found

1. Mockup mismatches first: they can replace whole components. Drop any finding about code that this removed.
2. Then the other findings, in the same batch.
3. Recheck only what failed or was touched: rerun each finding's test or repro, and render the changed screens again. Still open → one more batch. Two fix batches is the limit.

Every finding goes into a batch, whatever its severity. After the second one, only a cosmetic mockup mismatch or a medium or low finding may still be open. List each in the commit body as `Leftover: <file:line or screen> — <problem>`; the run goes on. A red test, a failed typecheck, a failed proof or an open high finding is never a leftover: stop and report it. In a `/sdlc chain` run the [fix bar](../sdlc/chain.md#fix-bar) allows less.

New feedback from a person starts a new batch and a new count.

## Resuming

The checkpoint commit has the body line `Checkpoint: pass 1`. The last commit of branch `<KEY>` carries it → pass 1 of this ticket is done, whatever you remember (on any other branch it is another ticket's: leave that branch alone): keep any uncommitted work, which belongs to pass 2, run steps 2 and 6 for the ACs and the test command, then go to step 8.5. Skip the clean-tree check, the plan, the baseline and step 8: each would stop on work that is already under way or repeat it. Step 10 replaces that commit, so the line never ships.
