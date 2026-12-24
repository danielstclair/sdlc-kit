### Added

- A prohibition in the asks ledger can carry an exception for the factory (`asks.sh except-factory`): a run of the switched-on factory may push its own ticket's branch and open its PR, and nothing else. Your own sessions stay under the rule.

### Changed

- A factory run checks the asks ledger before it pushes its branch or opens its PR, and can no longer change your asks.
