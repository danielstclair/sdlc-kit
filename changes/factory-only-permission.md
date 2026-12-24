### Added

- A prohibition in the asks ledger can carry an exception for the factory (`asks.sh except-factory`): a run of the switched-on factory may push its own ticket's branch and open its PR, and nothing else. Your own sessions, and batches you type, stay under the rule.

### Changed

- A run of the switched-on factory can no longer push what your recorded asks forbid, nor change those asks, whatever the guard switches say.
