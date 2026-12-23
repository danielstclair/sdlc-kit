# Journey Audit Report: `<Application or Feature Scope>`

- **Audit Run ID**: `<audit_run_id>`
- **Previous Run ID**: `<previous_run_id or none>`
- **Audit Mode**: `<mode>`
- **Audited At (UTC)**: `<YYYY-MM-DDTHH:MM:SSZ>`
- **App Version / Commit**: `<version / sha>`

---

## 1. Executive Summary

`<2–4 concise paragraphs summarizing overall journey health, headline P0/P1 risks, UX friction hotspots, verification mode (runtime+code vs static-only), and top priority actions.>`

| Metric | Value |
|---|---|
| Features discovered / audited | `<X / Y>` |
| In-scope transitions verified / discovered | `<V / D>` (`<pct>%`) |
| Healthy / Failed / Blocked / Unverified transitions | `<H / F / B / U>` |
| Functional findings (P0 / P1 / P2 / P3 / P4) | `<p0 / p1 / p2 / p3 / p4>` |
| UX findings (P0 / P1 / P2 / P3 / P4) | `<p0 / p1 / p2 / p3 / p4>` |
| Regressions since previous audit | `<count or N/A>` |

## 2. Scope and Testing Environment

- **In scope**: `<features, roles, flows>`
- **Out of scope**: `<excluded areas and why>`
- **Runtime environment**: `<URL / build / harness / static-only>`
- **Verification limitations**: `<what could or could not be exercised live>`
- **Stopping conditions & assumptions**: `<equivalence classes, safety boundaries, test data>`
- **Remaining unknowns**: `<unexplored edge cases or hidden states>`

## 3. Feature Inventory

See `feature-index.md` for full cards.

| Feature ID | Name | Status | Transitions (Verified/Discovered) | Functional Bugs | UX Findings | Journey |
|---|---|---|---|---|---|---|
| `feat.<slug>` | `<Name>` | `audited` | `<V/D>` | `<N>` | `<N>` | `features/<slug>/journey.md` |

## 4. Application Journey Map

See `application-map.mmd` (for large apps, each feature links to its own `features/<slug>/journey.mmd` to stay legible).

```mermaid
flowchart LR
  classDef pass fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef broken fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
  classDef deadend fill:#7f1d1d,stroke:#450a0a,color:#ffffff
  classDef friction fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef unverified fill:#e2e8f0,stroke:#475569,color:#1e293b
  classDef blocked fill:#f3e8ff,stroke:#7e22ce,color:#581c87
  classDef regressed fill:#ffedd5,stroke:#c2410c,color:#7c2d12

  subgraph Legend
    L1[PASS]:::pass
    L2[BROKEN]:::broken
    L3[DEAD END]:::deadend
    L4[UX FRICTION]:::friction
    L5[UNVERIFIED]:::unverified
    L6[BLOCKED]:::blocked
    L7[REGRESSED]:::regressed
  end
```

## 5. Individual Feature Decision Trees

Embed or link each feature's readable decision tree (`features/<slug>/journey.md`) and Mermaid diagram (`features/<slug>/journey.mmd`).

## 6. Coverage Statistics

Rollup from `features/<slug>/coverage.json`. Functional outcomes and UX overlays are reported separately. Never equate 100% of discovered in-scope transitions with exhaustive application coverage.

| Feature | States | In-Scope Transitions | Attempted | Verified | Coverage % | Healthy | Failed | Blocked | Unverified | UX Friction | Pending Queue |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `<feature>` | `0` | `0` | `0` | `0` | `0.0%` | `0` | `0` | `0` | `0` | `0` | `0` |

## 7. Critical and High-Priority Findings (P0 / P1)

| ID | Severity | Confidence | Kind | Feature | Classification | Verification | Status | Summary | Details |
|---|---|---|---|---|---|---|---|---|---|
| `BUG-001` | `P1` | `high` | `functional` | `<feat>` | `broken_branch` | `runtime+code-confirmed` | `New` | `<short summary>` | `features/<slug>/findings.md` |

## 8. Functional Bugs

List every `BUG-NNN` finding grouped by feature or severity, linking to its full 22-field entry in `features/<slug>/findings.md` and evidence folder.

## 9. Broken Branches and Dead Ends

Dedicated summary of every `broken_branch`, `dead_end`, `orphaned_state`, `infinite_loop`, `broken_recovery`, and `lost_state` transition so engineers can see exactly where users get stuck.

| Branch ID | Feature | State / Transition | Failure Type | Finding | Recovery Possible? |
|---|---|---|---|---|---|
| `tr.<feat>.<id>` | `<feat>` | `<from> -- <action> --> <to>` | `dead_end` | `BUG-003` | No |

## 10. UX and Accessibility Findings

List every `UX-NNN` finding with violated Nielsen heuristic / WCAG 2.2 criterion, specific user impact, severity, and concrete recommendation.

## 11. Cross-Feature Inconsistencies

Document interaction mismatches, unsynchronized views, contradictory labels, or broken return paths spanning two or more features.

## 12. Unverified and Blocked Branches

| Branch ID | Feature | Action | Status | Reason / Blocker | Next Step to Verify |
|---|---|---|---|---|---|
| `tr.<feat>.<id>` | `<feat>` | `<action>` | `unverified` / `blocked` | `<why>` | `<how to unblock>` |

## 13. Recommended Repair Order

Ordered by severity, recoverability, frequency, blast radius, and confidence.

1. **`<BUG-NNN>` (`P1`)** — `<Why first, affected branches, effort/risk note>`
2. **`<BUG-NNN>` (`P1`)** — `<...>`

## 14. Suggested Regression Tests

| Finding | Target Test Seam | Scenario to Automate |
|---|---|---|
| `BUG-001` | `<E2E / integration / component test file>` | `<Given/When/Then>` |

## 15. Changes Since the Previous Audit

Populate from `history/<run-id>/diff.md` (or note "Initial baseline audit — no prior run available").

- **Regressions**: `<branches/findings that broke since previous run>`
- **Resolved findings**: `<findings verified fixed against ACs>`
- **Recurring / persistent findings**: `<still open>`
- **New / changed / removed branches**: `<graph delta summary>`
- **Coverage delta**: `<previous % → current %>`
