# Journey Audit Workspace

This directory stores persistent functional and UX journey audit artifacts produced by `taste-test`.

## Directory Layout

- `feature-index.md` — Hierarchical feature inventory and audit status
- `summary.md` — Latest 15-section Final Audit Report
- `report.html` — Interactive report with the action plan; open it in any browser
- `application-map.mmd` — Cross-feature Mermaid application map
- `findings.json` — Canonical machine-readable findings registry
- `features/<slug>/` — Per-feature `graph.json`, `journey.md`, `journey.mmd`, `findings.md`, `coverage.json`, and `evidence/`
- `history/<run-id>/` — Immutable historical snapshots and run-to-run diffs

## Safety & Hygiene

- Never commit credentials, bearer tokens, private keys, or real PII into `.audits/`.
- Preserve prior runs under `history/<run-id>/`; never overwrite historical evidence.

## Run History

| Run ID | Date (UTC) | Mode | App Version / Commit | Scope | Notes |
|---|---|---|---|---|---|
| `<run-id>` | `<YYYY-MM-DDTHH:MM:SSZ>` | `<mode>` | `<version / sha>` | `<scope>` | `<summary>` |
