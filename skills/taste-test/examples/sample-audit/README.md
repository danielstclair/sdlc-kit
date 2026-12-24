# ShopFlow Journey Audit Workspace (Worked Example)

This directory is a complete worked example of `.audits/` artifacts produced across two consecutive runs (`run-20260401-baseline` and `run-20260415-post-refactor`). It demonstrates:

- Successful paths (`PASS`)
- A broken branch (`BUG-001`)
- A state preservation failure (`BUG-002`)
- A dead end (`BUG-003`)
- A recovery path (`Payment Declined → Retry → Order Confirmation [PASS]`)
- A UX friction finding (`UX-001`)
- An unverified branch (`Payment Timeout [UNVERIFIED]`)
- A regression (`BUG-004`) and a verified fix (`BUG-005`) between two runs

## Key Files

- [summary.md](summary.md) — 15-section Final Audit Report
- [feature-index.md](feature-index.md) — Feature inventory
- [application-map.mmd](application-map.mmd) — Application-level Mermaid map
- [findings.json](findings.json) — Machine-readable findings registry
- [features/checkout/journey.md](features/checkout/journey.md) — Checkout decision tree and transition ledger
- [features/checkout/findings.md](features/checkout/findings.md) — Full 22-field findings
- [history/run-20260415-post-refactor/diff.md](history/run-20260415-post-refactor/diff.md) — Run-to-run diff

## Run History

| Run ID | Date (UTC) | Mode | App Version / Commit | Scope | Notes |
|---|---|---|---|---|---|
| `run-20260401-baseline` | `2026-04-01T15:00:00Z` | `deep` | `2.4.0` (`a1b2c3d`) | `checkout` | Initial baseline audit (16/17 verified, 3 functional bugs, 1 UX finding) |
| `run-20260415-post-refactor` | `2026-04-15T16:20:00Z` | `regression` | `2.5.0` (`f9e8d7c`) | `checkout` | Post-refactor regression audit: `BUG-005` resolved, `BUG-004` regressed, `BUG-002` newly uncovered |
