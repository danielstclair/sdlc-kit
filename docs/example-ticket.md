# Add a --json flag to the report command

## Context
Teammates pipe `report` into scripts and scrape its table output, which breaks whenever a column changes. A machine-readable format removes the scraping.

## Goal
`report --json` prints the same rows as the table, as a JSON array on stdout, and nothing else.

## Acceptance criteria
AC1 — `--json` prints the rows as a JSON array
- Given a project with two reports
- When the user runs `report --json`
- Then stdout is a JSON array of two objects with the same fields as the table columns
- Verified by: unit — the formatter's output parses as JSON and has two entries

AC2 — an empty result is an empty array, not an error
- Given a project with no reports
- When the user runs `report --json`
- Then stdout is `[]` and the exit code is 0
- Verified by: unit — the formatter given no rows returns `[]`

AC3 — the default output is unchanged
- Given a project with two reports
- When the user runs `report` with no flag
- Then the table prints exactly as before
- Verified by: integration — the existing snapshot of the table output still matches

## Testing
Test command: `npm test`

T1 [AC1 · unit] two rows format to a two-element JSON array — `src/report/format.test.ts`
T2 [AC2 · unit] no rows format to `[]` — `src/report/format.test.ts`
T3 [AC3 · integration] the table snapshot is unchanged without the flag — `src/report/cli.test.ts`

Regression risk: other commands that share the formatter

## Scope
- In: the `--json` flag on `report`
- Out: JSON for any other command; pretty-printing options

## Pointers
- Repo: your-org/your-repo
- Files: `src/report/format.ts`, `src/report/cli.ts`
