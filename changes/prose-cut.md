### Changed

- `land` is now a mode of `release`: type `/sdlc-kit:release --until-clean [PR…]`. It does what `/sdlc-kit:land` did: reviews and fixes each PR until a round finds nothing medium or higher, then merges them in stack order, asking nothing between your request and the report. Unfinished runs carry over.
- `sdlc` loads less per run: the guard, tracker, resume, epic and less common asks rules moved into side files it reads only when they apply.

### Removed

- The `land` skill. Use `release --until-clean`.
- The deprecated `stc-mode` alias. Use `/sdlc chain <task>`.
