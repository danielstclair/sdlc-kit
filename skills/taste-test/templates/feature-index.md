# Feature Inventory

Hierarchical catalog of discovered application features, entry points, prerequisites, and audit status.

| Feature ID | Feature | Parent | User Goal | Entry Points | Roles / Prereqs | Audit Status | Journey |
|---|---|---|---|---|---|---|---|
| `feat.<slug>` | `<Feature Name>` | `-` | `<Primary user goal>` | `<Route / CTA / CLI>` | `<Auth / data prereqs>` | `audited` / `mapped` / `pending` | `features/<slug>/journey.md` |

## Feature Detail Cards

### `<Feature Name>` (`feat.<slug>`)

- **User goals**: `<What the user is trying to accomplish>`
- **Entry points**: `<Routes, links, modals, triggers>`
- **Prerequisites**: `<Auth state, fixtures, flags>`
- **Available actions**: `<Key actions>`
- **Decision points**: `<Major branches>`
- **Dependencies**: `<APIs, services, upstream features>`
- **Expected outcomes**: `<Observable outcomes and basis: documented / code-inferred / ux-standard>`
- **Completion states**: `<Truthful completion criteria>`
- **Exit points**: `<Cancel, back, close, abandon>`
- **Potential failure states**: `<Validation, network, conflict, timeout>`
- **Recovery paths**: `<Retry, edit, undo, alternate method>`
