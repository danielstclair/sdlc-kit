# Fix mode

Entered when `deliver` hands over a diagnosis of red local checks. The work is already on its feature branch, possibly with uncommitted changes.
- Skip steps 1.3 (clean tree), 2–4 (ticket, status, branch). Ticket key = first `[A-Z]+-\d+` in the branch name, and none → go on without one, never stop to ask for it; call `fetch-ticket` only when a fix depends on acceptance criteria.
- Step 5: a short fix plan covering each diagnosed failure — still a hard gate.
- Steps 6–9 as normal, without step 8.5: all diagnosed failures are one [batch](../passes.md#batches). Skip step 10: return to `/deliver` once the suite is green.
