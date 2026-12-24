# Systematic Branch Exploration Checklist

At every meaningful decision point, evaluate which items below apply to the current feature and queue them in `exploration_queue`. Do not blindly run every permutation—use **risk-based prioritization** and **equivalence classes** (see bottom).

## 1. Primary Paths (`primary_path`)

- [ ] Expected happy path from entry to truthful completion
- [ ] Alternative completion paths (e.g., guest vs. authenticated, keyboard vs. mouse, quick-add vs. wizard)
- [ ] Multiple entry points (nav bar, deep link, dashboard CTA, notification, redirect)
- [ ] First-time user experience (zero prior data, onboarding prompts, defaults)
- [ ] Returning user experience (saved preferences, existing records, history)
- [ ] Every supported user role and permission level (viewer, editor, admin, unauthenticated)

## 2. Navigation (`navigation`)

- [ ] Continue / Next step progression
- [ ] In-app Back button (does it preserve entered fields?)
- [ ] Cancel action (does it prompt on unsaved edits? does it cleanly discard?)
- [ ] Close dialog/drawer via button, Escape key, and backdrop click
- [ ] Browser Back and Forward buttons (including after form submit or modal close)
- [ ] Page Refresh / Reload mid-flow and on completion screen
- [ ] Direct navigation via URL / deep link (with valid, missing, and malformed params)
- [ ] Leave feature mid-way and return later
- [ ] Close and reopen a dialog/wizard (is stale error/input state cleared or preserved appropriately?)
- [ ] Switch between features and return to original context
- [ ] Abandon workflow partway and resume later

## 3. Input and Validation (`input_validation`)

- [ ] Valid representative input across all fields
- [ ] Empty / blank submission (required fields and all-optional forms)
- [ ] Invalid format (email, phone, date, URL, numeric, enum)
- [ ] Minimum and maximum boundaries (0, 1, min-1, min, max, max+1)
- [ ] Whitespace-only, leading/trailing whitespace, internal newlines
- [ ] Special characters, quotes, HTML/markdown-like text, Unicode, emoji, RTL scripts
- [ ] Very long content (overflow, truncation, layout breakage, server limits)
- [ ] Duplicate values (existing email, duplicate name/slug, unique constraints)
- [ ] Optional fields omitted vs. populated vs. cleared after prior save
- [ ] Correcting validation errors (does submit re-enable? do inline errors clear?)
- [ ] Resubmission after server-side validation failure
- [ ] Pasted content (formatted text, trailing spaces, auto-formatting inputs)

## 4. Application State (`application_state`)

- [ ] Empty state (zero items, no search matches, unassigned state)
- [ ] Loading state (initial load, slow transition, skeleton/spinner, disabled controls)
- [ ] Partial data (missing optional backend fields, incomplete onboarding)
- [ ] Existing populated data (large lists, pagination, filtering, sorting)
- [ ] Unsaved changes (navigation guard, dirty state indicator)
- [ ] Saved changes (dirty state clears, updated timestamps/values shown)
- [ ] Stale data (outdated client cache vs. updated server resource)
- [ ] Expired or revoked session mid-workflow (redirect and post-login return)
- [ ] Interrupted workflows (browser crash/reload, mid-upload cancel)
- [ ] Multiple tabs open to the same resource or workflow
- [ ] Repeated identical actions (double-click submit, repeat delete)
- [ ] Rapid consecutive actions (fast filter typing, rapid tab switching, race conditions)
- [ ] Changes made elsewhere in the application reflected in current view

## 5. Failure and Recovery (`failure_recovery`)

Use controlled test environments, local mocks, network throttling/interception, or existing test harnesses—never sabotage live production dependencies.

- [ ] Network interruption / offline mode mid-action
- [ ] Slow responses (in-flight spinners, prevent double submission, cancelability)
- [ ] Request failures (HTTP 400, 401, 403, 404, 409 conflict, 422, 429 rate limit, 500, 503)
- [ ] Request timeouts (clear message, safe retry, no orphaned partial state)
- [ ] Unavailable downstream dependency (payment gateway, search index, storage bucket)
- [ ] Failed save (preserves user's draft input so they do not retype everything)
- [ ] Partial completion (multi-step mutation fails at step 2—state remains consistent)
- [ ] Retry behavior (idempotent retry succeeds without duplicating records or charges)
- [ ] Undo / revert behavior where offered
- [ ] Recovery after errors (switching payment method, editing invalid field, re-authenticating)
- [ ] Prevention of accidental data loss (confirmations on destructive actions, draft retention)

## 6. Completion and Persistence (`completion_persistence`)

- [ ] Intended side effect actually occurred in persisted state (not just optimistic UI)
- [ ] Saved data persists after hard refresh and re-login
- [ ] Changes appear accurately in related screens, lists, counts, and detail views
- [ ] Success messages, toasts, and status badges are truthful
- [ ] Cancellation has its intended effect (no stray draft or side effect created)
- [ ] Subsequent actions remain available after completion (edit, view, create another, exit)
- [ ] Repeated submissions or refreshing the confirmation page do not create unintended duplicates

## 7. Cross-Feature Interactions (`cross_feature`)

- [ ] How mutations in this feature affect other features (permissions, quotas, totals, notifications)
- [ ] Downstream consequences of completed actions (e.g., deleting a project updates recent list, bookmarks, active context)
- [ ] Related views remain synchronized without manual hard refresh
- [ ] Consistency across similar workflows (confirm dialogs, save/cancel ordering, error placement, shortcuts)
- [ ] Ability to return cleanly to the original task after jumping to a helper flow (e.g., creating a nested entity inline)

## Prioritization & Avoiding Combinatorial Explosion

Prioritize exploration candidates by four factors:
1. **User impact** — blocks a primary goal or causes data/financial loss?
2. **Likelihood** — common user behavior or frequent error condition?
3. **Complexity** — multi-step state, async races, conditional branches, role splits?
4. **Irreversibility** — deletes data, charges money, publishes externally, mutates permissions?

To prevent combinatorial explosion:
- Partition inputs into **equivalence classes** (e.g., valid, empty, malformed, boundary-max, special-char) and test one sharp representative per class.
- Use **pairwise / risk-based combinations** rather than full Cartesian products (pair high-risk states like `guest` + `declined payment`, not every low-risk toggle).
- Merge structurally identical paths that lead to the exact same node with no historical state difference, while keeping paths separate whenever history alters behavior (e.g., first attempt vs. retry after error).
