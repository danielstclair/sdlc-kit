# Audit Modes

`taste-test` supports eight modes. When no mode is specified, default to **`audit`**. Parse natural-language requests into the closest mode and scope, combining modifiers where appropriate (for example, "Perform a full UX audit" selects `ux` focus across `full` application scope).

## Mode Matrix

| Mode | Trigger examples | Scope | Depth | Code edits | Primary outputs |
|---|---|---|---|---|---|
| `map` | "Map every feature", "Map onboarding" | App or feature | Discovery + state/branch graph; no deep testing | Never | `feature-index.md`, `application-map.mmd`, per-feature `graph.json` + `journey.md` + `journey.mmd` |
| `audit` *(default)* | "Audit onboarding", "Find broken branches in project creation" | Specified feature(s) | Happy path + high/medium risk alternate paths + UX pass | Never | Full `.audits/` artifacts for target feature(s) + `summary.md` |
| `deep` | "Deep audit checkout", "Stress-test billing edge cases" | Specified feature(s) | All 7 checklist categories, interruptions, retries, boundaries, cross-feature effects | Never | Exhaustive `graph.json`, `findings.json`, `coverage.json`, evidence, `summary.md` |
| `ux` | "UX audit", "Full UX and accessibility audit" | Feature or full app | Nielsen heuristics + WCAG 2.2 + interaction consistency + responsive/keyboard checks | Never | UX-focused findings (`UX-NNN`), journey friction overlays, `summary.md` |
| `regression` | "Regression audit", "Compare against last audit" | Prior audited features + newly added branches | Load prior `graph.json`/`findings.json`, match IDs, retest prior failures + healthy baselines | Never | Updated artifacts + `history/<run-id>/diff.md` & `diff.json` + Section 15 deltas |
| `full` | "Full audit of the app", "Audit every workflow" | Entire application | Feature-by-feature passes prioritized by user impact and risk | Never | Complete `.audits/` directory, `application-map.mmd`, rolled-up `summary.md` |
| `verify` | "Retest previously reported issues", "Verify BUG-001 and BUG-003" | Named findings or all open/in-progress findings | Re-execute repro steps & check every acceptance criterion + adjacent transitions | Never | Updated finding statuses (`Resolved`, `Regressed`, `Confirmed`, `Unable to verify`), refreshed evidence |
| `fix` | "Fix BUG-001", "Fix confirmed checkout bugs and verify" | Explicitly approved finding(s) | Reproduce → minimal fix → regression test → retest branch + neighbors → update graph | Only targeted fix + tests | Code patch, regression test, updated `.audits/` artifacts & evidence |

Every mode ends by running `taste-test.sh html`, so `.audits/report.html` always matches the latest artifacts.

## Mode Execution Details

### `map`
- Execute Discovery Phase and construct stable `feat.*`, `st.*`, and `tr.*` IDs.
- Mark transitions `functional_status: "unverified"`, `verification_method: "not_verified"`, `attempted: false`, `verified: false` unless directly observed during discovery.
- Populate `exploration_queue` with prioritized candidates for a follow-up `audit` or `deep` run.

### `audit` (Default)
- Discover the target feature, map its states and decision points, and systematically test primary paths plus high- and medium-priority branches across all applicable categories in [branch-checklist.md](branch-checklist.md).
- Perform a balanced functional + UX evaluation.
- Stop when all high- and medium-priority in-scope queue items are verified or explicitly recorded as `blocked`/`deferred`, and document remaining unknowns.

### `deep`
- Everything in `audit`, plus exhaustive risk-based exploration of:
  - Boundary inputs, whitespace/unicode, pasted content, resubmission after validation error
  - Refresh, browser back/forward, direct URL entry, abandon-and-resume, multi-tab conflicts
  - Controlled failure simulation (network drop, slow response, 4xx/5xx, timeout, failed save, partial completion)
  - Cross-feature downstream persistence and state synchronization
- Explicitly justify any equivalence-class pruning in `metadata.boundaries.stopping_conditions`.

### `ux`
- Walk the primary and key recovery paths evaluating every principle in [ux-heuristics.md](ux-heuristics.md).
- Inspect keyboard-only navigation, focus order/traps, accessible names/roles, contrast, responsive viewports, empty/loading/error clarity, and copy precision.
- Still record any functional defect encountered along the way as `BUG-NNN` so functional and UX telemetry remain cleanly separated.

### `regression`
- Snapshot or read the latest baseline in `.audits/history/` (or current `.audits/` before mutating).
- Preserve existing stable node/transition/finding IDs so diffs remain accurate.
- Retest: (a) all previously `broken`, `dead_end`, or `regressed` transitions, (b) previously `pass` high-risk transitions to catch silent regressions, and (c) newly discovered branches introduced since the prior commit.
- Run `taste-test.sh diff` to produce machine-readable and markdown deltas.

### `full`
- Run `map` first to create `.audits/feature-index.md` and prioritize features by business criticality, user traffic, and irreversibility.
- Audit features sequentially in isolated passes, saving incremental progress after each feature so interrupted sessions can resume cleanly.
- Aggregate findings, coverage, and cross-feature inconsistencies into `.audits/summary.md` and `.audits/application-map.mmd`.

### `verify`
- Load `.audits/findings.json` and filter to the requested IDs (or all non-`Resolved`/`Accepted` items).
- Never mark a finding `Resolved` merely because related code changed—re-execute the exact reproduction steps and verify every item in `acceptance_criteria`.
- Also check immediate neighbor transitions to confirm the fix did not break sibling paths.

### `fix`
- Requires explicit user instruction. Never auto-enter `fix` mode from `audit`, `deep`, `regression`, or `verify`.
- Follow the [Fix Mode procedure in methodology.md](methodology.md#fix-mode).
