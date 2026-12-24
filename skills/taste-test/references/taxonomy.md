# Issue Classification, Severity & Status Taxonomy

Use this standardized taxonomy across `.audits/findings.json`, per-feature `findings.md`, and `.audits/summary.md`. A single finding may carry multiple classifications when multiple failure modes co-occur (for example, `broken_recovery` + `dead_end`), while its top-level `kind` (`functional` or `ux`) keeps functional coverage cleanly separated from UX findings.

## 1. Functional Failure Classifications

| Code | Label | Definition |
|---|---|---|
| `broken_branch` | Broken branch | An action fails, throws, or produces an incorrect result |
| `dead_end` | Dead end | The user reaches a state with no working way to continue or recover |
| `missing_branch` | Missing branch | A necessary path (e.g., edit, cancel, fallback, role capability) is unavailable |
| `orphaned_state` | Orphaned state | A state has no appropriate entry point or no valid exit path |
| `infinite_loop` | Infinite loop | The user is repeatedly bounced back to an earlier state without progressing |
| `lost_state` | Lost state | User input, selection, or workflow progress unexpectedly disappears |
| `false_success` | False success | The UI claims success even though the intended operation did not complete |
| `silent_failure` | Silent failure | An action fails with no visible or accessible feedback to the user |
| `incorrect_transition` | Incorrect transition | An action navigates or transitions to the wrong state/screen |
| `inconsistent_state` | Inconsistent state | Different views, counters, or stores disagree about current state |
| `duplicate_action` | Duplicate action | Repeated or rapid interaction creates unintended duplicate records or effects |
| `broken_recovery` | Broken recovery | The user cannot recover after an error or validation failure |
| `persistence_failure` | Persistence failure | Saved changes disappear after navigation, reload, or re-authentication |

## 2. UX Finding Classifications

| Code | Label | Definition |
|---|---|---|
| `unnecessary_friction` | Unnecessary friction | Extra steps, delays, or effort required to complete a straightforward task |
| `confusing_navigation` | Confusing navigation | Unclear hierarchy, unpredictable back behavior, or disorienting transitions |
| `ambiguous_actions` | Ambiguous actions | Controls whose outcome is unclear before clicking (e.g., vague "OK"/"Cancel") |
| `misleading_labels` | Misleading labels | Copy, buttons, or headings that imply different behavior than what happens |
| `missing_feedback` | Missing feedback | No acknowledgement of in-progress work, state change, or action completion |
| `poor_error_messaging` | Poor error messaging | Cryptic, generic, blaming, or non-actionable error messages |
| `unclear_next_steps` | Unclear next steps | User finishes a step or hits a state without clear guidance on what to do next |
| `inconsistent_interaction_patterns` | Inconsistent interaction patterns | Similar workflows behave or look unpredictably different across the app |
| `excessive_cognitive_load` | Excessive cognitive load | Dense, unstructured UI requiring users to remember prior info or decode jargon |
| `unnecessary_repetition` | Unnecessary repetition | Forcing users to re-enter known data or repeat identical actions |
| `poor_discoverability` | Poor discoverability | Key capabilities or recovery paths are hidden or visually buried |
| `accessibility_barriers` | Accessibility barriers | Keyboard, screen-reader, focus, contrast, or semantic failures blocking access |
| `missing_empty_loading_or_error_states` | Missing empty, loading, or error states | Blank screens, frozen controls, or unstyled fallbacks during non-happy states |
| `poor_responsive_behavior` | Poor responsive behavior | Overflow, clipped actions, overlapping elements, or unusable mobile/narrow layouts |
| `lack_of_user_control` | Lack of user control | Missing undo, cancel, escape, or confirmation on destructive/irreversible actions |
| `preventable_user_mistakes` | Preventable user mistakes | Missing constraints, defaults, inline formatting, or guardrails that invite errors |

## 3. Severity Levels

Assess **severity** independently from **confidence**. A critical suspected bug is `P0` with `confidence: "low"`, not downgraded to `P3`.

- **`P0` — Critical**: Core application unusable; irrecoverable data loss; widespread failure of essential functionality; severe security/data-integrity failure.
- **`P1` — High**: Important user journey blocked; significant loss of progress; no reasonable recovery path; complete accessibility blocker on a core task.
- **`P2` — Medium**: Feature partially broken with a viable workaround; meaningful usability or accessibility issue causing notable friction or errors.
- **`P3` — Low**: Minor inconvenience, small visual or behavioral inconsistency, limited user impact.
- **`P4` — Improvement**: Optional enhancement, polish opportunity, or efficiency improvement with no broken expectation.

### Recommended Repair Ordering

When building Section 13 ("Recommended repair order") in the final report, sort by:
1. Severity (`P0` → `P4`)
2. Recoverability (no workaround / data loss first)
3. Frequency & affected user proportion (all users / always > niche / intermittent)
4. Business impact and blast radius (root causes affecting multiple branches first)
5. Confidence (runtime-confirmed ahead of unverified hypotheses of equal impact)

`taste-test.sh html` applies this order to `report.html` from the recorded fields: severity, classifications with no way back (`dead_end`, `infinite_loop`, `lost_state`, `persistence_failure`, `false_success`, `silent_failure`), regressions, frequency, affected branch count, confidence. If you rank Section 13 differently, state why there.

## 4. Confidence & Verification Method

- **Confidence**: `high` (reproduced or unambiguously proven in code), `medium` (strongly evidenced but environment-dependent or partial), `low` (suspected from indirect evidence; requires targeted confirmation).
- **Verification method**:
  - `runtime-confirmed`
  - `code-confirmed`
  - `runtime+code-confirmed`
  - `suspected`
  - `ux-recommendation`

## 5. Finding Lifecycle Statuses

| Status | Meaning |
|---|---|
| `New` | First discovered in the current audit run |
| `Open` | Known from a prior run, still reproducible or unresolved |
| `Confirmed` | Re-verified in a follow-up `verify` or `regression` run |
| `In progress` | Remediation underway |
| `Resolved` | Verified fixed against every acceptance criterion in a current run |
| `Regressed` | Previously `Resolved` (or previously passing branch) broke again |
| `Unable to verify` | Could not be retested due to blocker or missing runtime access |
| `Accepted` | Known issue explicitly accepted by product/engineering as won't-fix or expected |

Never transition a finding to `Resolved` solely because source code changed; verify every acceptance criterion first.

## 6. Root-Cause Consolidation

When multiple broken transitions stem from the same underlying defect (for example, three forms sharing one broken validation hook):
- Create **one** canonical finding ID (`BUG-NNN` or `UX-NNN`).
- List every affected state/transition ID in `affected_branch_ids`.
- Reference that single finding ID from every affected node/transition in `graph.json`.
- Document the primary repro steps plus any branch-specific variations.
