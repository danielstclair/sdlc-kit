# Builtin steps

The kit's own version of the steps `implement` and `deliver` would otherwise hand to another plugin's skill. Nothing here needs another plugin.

## Which skill runs a step

Steps: `plan` (implement 5), `tdd` (implement 8), `pr` (deliver 5), `review` (implement 8.5). For the step at hand:
1. Read `skills.<step>` from the sdlc config: `bash ${CLAUDE_PLUGIN_ROOT}/skills/sdlc/config.sh <REPO> .skills.<step>`. Empty output is the same as absent.
2. A skill name → load that skill. It is not in this session's skill list → say so in one line and use the builtin below.
3. `builtin` → the builtin below.
4. Absent → the default named in the table when it is in this session's skill list, else the builtin.

| Step | Default skill | Builtin |
|------|---------------|---------|
| `plan` | `superpowers:writing-plans` | [Plan](#plan) |
| `tdd` | `mattpocock-skills:tdd` | [TDD](#tdd) |
| `pr` | `mattpocock-skills:pr` | [PR body](#pr-body) |
| `review` | none | the three-axis review in `implement` step 8.5 |

A configured or default skill supplies structure only. The gates in `implement` and `deliver` stay as written, and a skill's own save-to-file or hand-off steps are skipped. The order of work is always [`passes.md`](passes.md). A `review` skill is run without questions, in an unattended run and outside one, and returns findings as `file:line — problem — fix — evidence`, one per line, or `none`; `implement` step 8.5 verifies each before applying it.

## Plan

1. List the files to create or change, each with one line on why.
2. Write the Interface: exported names and signatures the tests will call.
3. Group the work by file and root cause, in the order it will be written. All of it is built before the tests run ([`passes.md`](passes.md)).
4. Name what is out of scope and what could break elsewhere.
5. Ask about anything the ticket leaves open before presenting the plan.

## TDD

1. Pick the seam: the highest public boundary that still shows the behavior. Tests call only that.
2. Write the failing tests for every behavior first, run them once and see each fail for the right reason. Then write the least code that passes them all, per [Batches](passes.md#batches).
3. Refactor only while green. Never weaken a test to get there.
4. Test what a caller can observe, not how the code is built inside. Cover the failure path of each behavior.

## PR body

1. Fill the repo's `.github/PULL_REQUEST_TEMPLATE*` when it has one; otherwise use the sections below.
2. **What and why**: two or three sentences a reviewer can read cold, leading with the problem.
3. **How it was verified**: the test command and its result, plus manual checks the reviewer still owes.
4. **Risk**: what could break and how to roll it back.
5. Link the ticket. Skip anything the diff already says.
