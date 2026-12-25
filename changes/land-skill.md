### Added

- `/sdlc-kit:land [PR…]` reviews and fixes each PR until a round finds nothing medium or higher, runs the repo's own checks on the exact commit, then merges the PRs in stack order. It leaves a PR out when a problem survives two fixes or after five rounds.
