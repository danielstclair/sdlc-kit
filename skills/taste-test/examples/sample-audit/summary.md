# Journey Audit Report: ShopFlow Checkout (v2.5.0 Regression Audit)

- **Audit Run ID**: `run-20260415-post-refactor`
- **Previous Run ID**: `run-20260401-baseline`
- **Audit Mode**: `regression`
- **Audited At (UTC)**: `2026-04-15T16:20:00Z`
- **App Version / Commit**: `2.5.0` (`f9e8d7c`)

---

## 1. Executive Summary

While ShopFlow `v2.5.0` successfully fixed the critical `P0` duplicate-order bug on confirmation reload ([BUG-005](features/checkout/findings.md#bug-005-refreshing-the-order-confirmation-page-triggers-a-duplicate-order-submission)), the pricing-store refactor introduced a `P1` **regression** where promo code `SAVE10` displays a false-success toast without reducing the order total ([BUG-004](features/checkout/findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression)). Two previously reported `P1` recovery failures remain unresolved: guest email correction leaves Continue permanently disabled ([BUG-001](features/checkout/findings.md#bug-001-guest-checkout-continue-button-stays-permanently-disabled-after-correcting-an-invalid-email)), and switching payment method after a declined card crashes into an unrecoverable dead end ([BUG-003](features/checkout/findings.md#bug-003-changing-payment-method-after-a-declined-card-crashes-into-an-unrecoverable-dead-end)).

A newly explored state-preservation branch also revealed that refreshing or pressing Back wipes entered shipping address drafts ([BUG-002](features/checkout/findings.md#bug-002-browser-back-or-page-reload-drops-entered-shipping-address-draft)), and canceling the New Address form still silently discards input and bounces back to `/cart` ([UX-001](features/checkout/findings.md#ux-001-canceling-the-new-address-form-discards-unsaved-input-silently-and-exits-back-to-cart)). **Recommendation**: hold `v2.5.0` promotion until `BUG-004`, `BUG-003`, and `BUG-001` are fixed and regression-tested.

| Metric | Value |
|---|---|
| Features discovered / audited | `1 / 1` |
| In-scope transitions verified / discovered | `17 / 18` (`94.4%`) |
| Healthy / Failed / Blocked / Unverified transitions | `13 / 4 / 0 / 1` |
| Active functional findings (P0 / P1 / P2 / P3 / P4) | `0 / 3 / 1 / 0 / 0` *(plus 1 Resolved P0)* |
| Active UX findings (P0 / P1 / P2 / P3 / P4) | `0 / 0 / 1 / 0 / 0` |
| Regressions since previous audit | `1` (`BUG-004`) |

## 2. Scope and Testing Environment

- **In scope**: Checkout feature (`feat.checkout`) — empty cart, guest & authenticated flows, promo codes, Back/Refresh draft retention, payment success/decline/retry/switch/timeout, confirmation reload.
- **Out of scope**: Live production payment charges, third-party Apple Pay sheet.
- **Runtime environment**: Playwright Chromium against `https://staging.shopflow.example.test` (`v2.5.0`, commit `f9e8d7c`) with Stripe test-mode sandbox and synthetic test accounts.
- **Verification limitations**: Hosted Stripe sandbox cannot inject a 30-second hung response, so `tr.checkout.payment_review__gateway_timeout__payment_timeout` remains `unverified`.
- **Stopping conditions & assumptions**: All prior failed branches and high/medium risk equivalence classes were verified; staging tax calculation assumed to mirror production.
- **Remaining unknowns**: Gateway timeout UI recovery and idempotency after a dropped TCP connection.

## 3. Feature Inventory

See [feature-index.md](feature-index.md) for full details.

| Feature ID | Name | Status | Transitions (Verified/Discovered) | Active Functional Bugs | UX Findings | Journey |
|---|---|---|---|---|---|---|
| `feat.checkout` | Checkout | `audited` | `17 / 18` | `4` *(+1 resolved)* | `1` | [journey.md](features/checkout/journey.md) |

## 4. Application Journey Map

See [application-map.mmd](application-map.mmd) and feature-level [journey.mmd](features/checkout/journey.mmd).

```mermaid
flowchart LR
  classDef pass fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef broken fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d
  classDef deadend fill:#7f1d1d,stroke:#450a0a,color:#ffffff
  classDef friction fill:#fef3c7,stroke:#b45309,color:#78350f
  classDef unverified fill:#e2e8f0,stroke:#475569,color:#1e293b
  classDef blocked fill:#f3e8ff,stroke:#7e22ce,color:#581c87
  classDef regressed fill:#ffedd5,stroke:#c2410c,color:#7c2d12

  subgraph Legend
    L1[PASS]:::pass
    L2[BROKEN]:::broken
    L3[DEAD END]:::deadend
    L4[UX FRICTION]:::friction
    L5[UNVERIFIED]:::unverified
    L6[BLOCKED]:::blocked
    L7[REGRESSED]:::regressed
  end

  feat_checkout["Checkout (94.4% verified, 4 failed, 5 UX)"]:::broken
```

## 5. Individual Feature Decision Trees

Full decision tree and transition table: [features/checkout/journey.md](features/checkout/journey.md).

```text
Checkout
├── Empty Cart
│   └── Click Return to shopping -> Product Catalog [PASS]
└── Populated Cart
    ├── Apply promo code SAVE10 -> Populated Cart [REGRESSED / FRICTION — BUG-004] (loop)
    ├── Proceed as guest -> Guest Email Step [PASS]
    │   ├── Enter valid guest email and shipping -> Payment Review [PASS]
    │   │   ├── Submit valid test card -> Order Confirmation [PASS]
    │   │   │   └── Hard refresh confirmation page -> Order Confirmation [PASS — BUG-005] (loop)
    │   │   ├── Submit declined test card -> Payment Declined [PASS]
    │   │   │   ├── Update card to valid test card and click Retry -> Order Confirmation [PASS] (shared destination)
    │   │   │   └── Click Change payment method -> Payment Method Dead End [DEAD END / FRICTION — BUG-003]
    │   │   └── Payment gateway times out after 30s -> Payment Timeout [UNVERIFIED]
    │   └── Submit malformed email 'buyer@' -> Guest Email Invalid [PASS]
    │       └── Correct email to valid address and click Continue -> Payment Review [BROKEN / FRICTION — BUG-001] (shared destination)
    └── Proceed as authenticated customer -> Authenticated Address Selection [PASS]
        ├── Select existing address and continue -> Payment Review [PASS] (shared destination)
        └── Click Add new address -> New Address Form [PASS]
            ├── Save valid new address -> Payment Review [PASS] (shared destination)
            ├── Refresh page mid-form or navigate Back from Payment to edit address -> New Address Form [BROKEN / FRICTION — BUG-002] (loop)
            └── Click Cancel with unsaved address fields -> Populated Cart [PASS / FRICTION — UX-001] (loop)
```

## 6. Coverage Statistics

Calculated from [coverage.json](features/checkout/coverage.json). Functional outcomes and UX overlays are tracked independently so UX friction on passing transitions (`UX-001`) does not distort functional pass rates. Coverage (`94.4%`) reflects verified in-scope discovered transitions only—not exhaustive proof of the entire application.

| Feature | States | In-Scope Transitions | Attempted | Verified | Coverage % | Healthy | Failed | Blocked | Unverified | UX Friction | Pending Queue |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `checkout` | `12` | `18` | `17` | `17` | `94.4%` | `13` | `4` | `0` | `1` | `5` | `1` |

## 7. Critical and High-Priority Findings (P0 / P1)

| ID | Severity | Confidence | Kind | Feature | Classification | Verification | Status | Summary | Details |
|---|---|---|---|---|---|---|---|---|---|
| `BUG-004` | `P1` | `high` | `functional` | `checkout` | `false_success`, `broken_branch`, `inconsistent_state` | `runtime+code-confirmed` | `Regressed` | Promo `SAVE10` shows success toast without reducing total | [BUG-004](features/checkout/findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression) |
| `BUG-003` | `P1` | `high` | `functional` | `checkout` | `dead_end`, `broken_recovery` | `runtime+code-confirmed` | `Confirmed` | Changing payment method after decline crashes into dead end | [BUG-003](features/checkout/findings.md#bug-003-changing-payment-method-after-a-declined-card-crashes-into-an-unrecoverable-dead-end) |
| `BUG-001` | `P1` | `high` | `functional` | `checkout` | `broken_branch`, `broken_recovery` | `runtime+code-confirmed` | `Confirmed` | Continue stays disabled after correcting invalid guest email | [BUG-001](features/checkout/findings.md#bug-001-guest-checkout-continue-button-stays-permanently-disabled-after-correcting-an-invalid-email) |
| `BUG-005` | `P0` | `high` | `functional` | `checkout` | `duplicate_action`, `broken_branch` | `runtime+code-confirmed` | `Resolved` | Refreshing confirmation no longer duplicates order | [BUG-005](features/checkout/findings.md#bug-005-refreshing-the-order-confirmation-page-triggers-a-duplicate-order-submission) |

## 8. Functional Bugs

- [BUG-004](features/checkout/findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression) (`P1`, `Regressed`) — Promo code `SAVE10` false-success overcharge.
- [BUG-003](features/checkout/findings.md#bug-003-changing-payment-method-after-a-declined-card-crashes-into-an-unrecoverable-dead-end) (`P1`, `Confirmed`) — Dead end on Change payment method after decline.
- [BUG-001](features/checkout/findings.md#bug-001-guest-checkout-continue-button-stays-permanently-disabled-after-correcting-an-invalid-email) (`P1`, `Confirmed`) — Guest email validation recovery stuck disabled.
- [BUG-002](features/checkout/findings.md#bug-002-browser-back-or-page-reload-drops-entered-shipping-address-draft) (`P2`, `New`) — Refresh/Back wipes unsaved shipping address draft.
- [BUG-005](features/checkout/findings.md#bug-005-refreshing-the-order-confirmation-page-triggers-a-duplicate-order-submission) (`P0`, `Resolved`) — Verified fixed in `v2.5.0`.

## 9. Broken Branches and Dead Ends

| Branch ID | Feature | Transition | Failure Type | Finding | Recovery Possible? |
|---|---|---|---|---|---|
| `tr.checkout.payment_declined__change_method__payment_method_crash` | `checkout` | `payment_declined` → `payment_method_crash` | `dead_end` | [BUG-003](features/checkout/findings.md#bug-003-changing-payment-method-after-a-declined-card-crashes-into-an-unrecoverable-dead-end) | No (requires hard reload and restart) |
| `tr.checkout.cart_populated__apply_promo__cart_populated` | `checkout` | `cart_populated` → `cart_populated` | `false_success`, `broken_branch` | [BUG-004](features/checkout/findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression) | No (total stays full price) |
| `tr.checkout.guest_email_invalid__correct_email__payment_review` | `checkout` | `guest_email_invalid` → `payment_review` | `broken_branch`, `broken_recovery` | [BUG-001](features/checkout/findings.md#bug-001-guest-checkout-continue-button-stays-permanently-disabled-after-correcting-an-invalid-email) | Only via full page reload |
| `tr.checkout.auth_new_address__refresh_draft__auth_new_address` | `checkout` | `auth_new_address` → `auth_new_address` | `lost_state`, `persistence_failure` | [BUG-002](features/checkout/findings.md#bug-002-browser-back-or-page-reload-drops-entered-shipping-address-draft) | Only by retyping all 6 fields |

## 10. UX and Accessibility Findings

- [UX-001](features/checkout/findings.md#ux-001-canceling-the-new-address-form-discards-unsaved-input-silently-and-exits-back-to-cart) (`P2`, `Confirmed`) — Violates Nielsen #3 (*User control and freedom*) and #5 (*Error prevention*): clicking Cancel on a dirty New Address form silently wipes input and redirects to `/cart` instead of returning to the shipping address selector with a discard guard.

## 11. Cross-Feature Inconsistencies

- **Cart vs. Payment totals (`BUG-004`)**: Backend promo API persists `appliedPromos`, while the client pricing selector reads `discounts`, causing Cart and Payment views to disagree with the backend promo acceptance toast.
- **Cancel navigation pattern (`UX-001`)**: Account Settings → Add Address returns to the Address Book list on Cancel, whereas Checkout → Add New Address exits the entire checkout wizard to `/cart`.

## 12. Unverified and Blocked Branches

| Branch ID | Feature | Action | Status | Reason / Blocker | Next Step to Verify |
|---|---|---|---|---|---|
| `tr.checkout.payment_review__gateway_timeout__payment_timeout` | `checkout` | Payment gateway times out after 30s | `unverified` | Hosted Stripe sandbox does not simulate 30s hung responses | Run locally with Playwright `page.route` delay or mock gateway proxy |

## 13. Recommended Repair Order

1. **`BUG-004` (`P1`, Regressed)** — Active financial overcharge with false-success messaging introduced in `v2.5.0`; small, high-confidence fix in `src/stores/pricingSelector.ts:38-46`.
2. **`BUG-003` (`P1`, Confirmed)** — Unrecoverable dead end blocking payment-decline recovery for all customers who switch methods.
3. **`BUG-001` (`P1`, Confirmed)** — Blocks guest checkout on any email typo; trivial fix in `GuestEmailForm.tsx`.
4. **`BUG-002` (`P2`, New)** — Draft state loss on reload/Back; add `sessionStorage` draft sync.
5. **`UX-001` (`P2`, Confirmed)** — Fix Cancel destination and dirty-form discard guard in `AddressForm.tsx`.

## 14. Suggested Regression Tests

| Finding | Target Test Seam | Scenario to Automate |
|---|---|---|
| `BUG-004` | `e2e/checkout.promo-code-total.spec.ts` | Apply `SAVE10` on `$120.00` cart; assert `$108.00` in Cart, Payment Review, reload, and final receipt |
| `BUG-003` | `e2e/checkout.decline-switch-method.spec.ts` | Submit declined card, click Change payment method, assert zero console errors, finish with valid card |
| `BUG-001` | `e2e/checkout.guest-email-recovery.spec.ts` | Submit `buyer@`, assert error, edit to `buyer@example.test`, assert Continue re-enables and advances |
| `BUG-002` | `e2e/checkout.address-draft-persistence.spec.ts` | Populate 6 address fields, reload page, assert all 6 fields retain values |
| `UX-001` | `e2e/checkout.new-address-cancel.spec.ts` | Dirty New Address form, click Cancel, assert discard prompt and return to `/checkout?step=shipping` |

## 15. Changes Since the Previous Audit

Generated via `taste-test.sh diff` — full details in [history/run-20260415-post-refactor/diff.md](history/run-20260415-post-refactor/diff.md).

- **Regressions**: `tr.checkout.cart_populated__apply_promo__cart_populated` regressed from `pass` to `regressed` ([BUG-004](features/checkout/findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression)).
- **Resolved findings**: [BUG-005](features/checkout/findings.md#bug-005-refreshing-the-order-confirmation-page-triggers-a-duplicate-order-submission) (`tr.checkout.confirmation__refresh__confirmation` transitioned `broken` → `pass` after verifying GET-only reload).
- **New findings**: [BUG-002](features/checkout/findings.md#bug-002-browser-back-or-page-reload-drops-entered-shipping-address-draft) uncovered on newly added draft-persistence transition `tr.checkout.auth_new_address__refresh_draft__auth_new_address`; [BUG-004](features/checkout/findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression) introduced in `v2.5.0`.
- **Recurring findings**: `BUG-001`, `BUG-003`, `UX-001` remain `Confirmed`.
- **Coverage delta**: `94.1%` (`16/17`) → `94.4%` (`17/18`, `+0.3 pp`); healthy transitions `13 → 13`; failed transitions `3 → 4`.
