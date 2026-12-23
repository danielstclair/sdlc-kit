# Finding Template

Use this structure for every finding in `.audits/features/<feature>/findings.md`. Keep the matching structured entry in `.audits/findings.json`. Consolidate duplicates that share a root cause and list every affected branch ID.

```markdown
### <BUG-NNN or UX-NNN>: <Descriptive Title>

- **Stable issue ID**: `<BUG-NNN or UX-NNN>`
- **Feature**: `<Feature Name>` (`feat.<slug>`)
- **Affected branch IDs**: `tr.<feature>.<id-1>`, `st.<feature>.<id-2>`
- **Classification**: `<taxonomy_code_1>`, `<taxonomy_code_2>` (`functional` | `ux`)
- **Severity**: `P0` | `P1` | `P2` | `P3` | `P4`
- **Confidence**: `high` | `medium` | `low`
- **Verification method**: `runtime-confirmed` | `code-confirmed` | `runtime+code-confirmed` | `suspected` | `ux-recommendation`
- **Current status**: `New` | `Open` | `Confirmed` | `In progress` | `Resolved` | `Regressed` | `Unable to verify` | `Accepted`
- **Reproduction frequency**: `always` | `intermittent` | `conditional` | `once` | `static-only`

**Preconditions**
1. `<Precondition 1>`
2. `<Precondition 2>`

**Exact reproduction steps**
1. `<Step 1>`
2. `<Step 2>`
3. `<Step 3>`

**Expected behavior**
`<Clear statement of expected outcome>`

**Basis for the expectation**
`<documented (spec/PRD/ticket) | code-inferred | ux-standard (heuristic / WCAG criterion)>`

**Actual behavior**
`<Exact observed or statically traced behavior>`

**User impact**
`<Specific impact on the user's goal, progress, or accessibility>`

**Supporting evidence**
- `<features/<slug>/evidence/file.png>` — `<caption/what it proves>`
- `<console/network/test output snippet or log path>`

**Likely root cause**
`<Root cause analysis, or "Not yet established (requires deeper inspection)">`

**Relevant source files and line numbers**
- `<path/to/file.ext:42-58>` — `<symbol or logic involved>`

**Recommended fix**
`<Minimal, concrete fix addressing the root cause>`

**Acceptance criteria**
- [ ] `<Testable criterion 1>`
- [ ] `<Testable criterion 2>`

**Suggested regression test**
`<Concrete automated E2E/integration/unit test description and target seam>`
```
