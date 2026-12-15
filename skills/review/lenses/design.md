# Lens: design

Apply each item to the structure the diff creates or changes:

- **Boundaries**: each new or changed module has one reason to change; the diff keeps domain logic out of transport, UI and persistence layers.
- **Coupling**: imports flow in the repo's established direction; no new cycles; callers depend on interfaces, not on another module's internals.
- **Depth**: modules hide more than they expose — a small interface over real work. Shallow pass-through layers, wrappers and one-caller abstractions are findings.
- **Public API shape**: new exported functions, types, routes and events are minimal, named for the domain, hard to misuse (types that make invalid states unrepresentable), and consistent with sibling APIs.
- **Data model**: types model the domain; optional fields and boolean flags that encode states are a missing union or enum.
- **Fit**: the change uses existing helpers, patterns and libraries the repo already has rather than adding a parallel one.
- **Change cost**: the next likely change (a new variant, a second caller) lands in one place.
