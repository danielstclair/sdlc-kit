# Unattended

Unattended = inside an [unattended run](../../sdlc/autonomous.md#unattended-runs) past its gate. Inside such a run every gate above has one fixed answer; never ask:
- Step 4.2 and W1.2: base branch = `origin/HEAD`.
- W3: run the setup list as built.
- Step 5: plan from the scoper's brief when the run has one, else from the ticket's ACs, `T#`s and `## Interface`; derive `Seams:` from the same `## Interface`; no ExitPlanMode, no clarifying questions.
- Steps 5 and 8: resolve the skill for the step per [`builtin.md`](../builtin.md) with no question; a named skill missing from the session falls back to the builtin.
- Step 6: use the resolved test command.
- Step 8.3: a test that contradicts its AC → hard stop (ticket ambiguous).
- Step 8 testless: manual-only ACs go under Manual checks (the approval at the run's gate covers them). An AC only about [appearance](../passes.md#mockup-check) passes on its screenshot. Any other AC with no possible automated test → hard stop.
- Steps 8 and 8.5: a mockup and an AC that [`passes.md`](../passes.md#when-a-test-may-change) can't reconcile → hard stop (ticket ambiguous). Cosmetic leftovers don't stop the run: the PR opens and lists them.
- Step 8.5: a configured `skills.review` skill asks nothing and returns its findings as `file:line — problem — fix — evidence`, which step 8.5's verify step then checks; no configured skill → the three reviewers.
- Step 9.6: prove-it runs under its own `## Unattended` section; a second `pass: false` → hard stop with the findings and evidence dir. A partial proof goes on, and each unproven AC is a blocker in the calling run's report, so the run never ends as ready.
- Step 10: commit, then return to the calling run (`sdlc`, including its chain mode) without offering `/deliver`.
- Fix mode step 5: no gate; apply the fix plan.
