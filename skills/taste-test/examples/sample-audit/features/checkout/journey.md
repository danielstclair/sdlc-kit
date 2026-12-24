# Journey Map: Checkout (`feat.checkout`)

- **Audit Run**: `run-20260415-post-refactor` (compared against `run-20260401-baseline`)
- **Mode**: `regression`
- **App Version / Commit**: `2.5.0` (`f9e8d7c`)
- **Environment**: `browser` (`runtime_available: true`, Playwright Chromium against staging)
- **Artifacts**: [graph.json](graph.json) | [journey.mmd](journey.mmd) | [findings.md](findings.md) | [coverage.json](coverage.json) | [evidence](evidence/README.md)

## Decision Tree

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

## State Flowchart

See [journey.mmd](journey.mmd) (generated deterministically from [graph.json](graph.json)).

## Transition Ledger

| Transition ID | From → To | Action | Category | Functional | UX | Verification | Findings |
|---|---|---|---|---|---|---|---|
| `tr.checkout.cart_empty__return_to_shop__catalog` | `cart_empty` → `catalog` | Click Return to shopping | `primary_path` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.cart_populated__apply_promo__cart_populated` | `cart_populated` → `cart_populated` | Apply promo code SAVE10 | `input_validation` | `regressed` | `friction` | `runtime+code` | [BUG-004](findings.md#bug-004-promo-code-save10-displays-a-success-toast-without-reducing-the-order-total-regression) |
| `tr.checkout.cart_populated__start_guest__guest_email` | `cart_populated` → `guest_email` | Proceed as guest | `primary_path` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.guest_email__valid_email__payment_review` | `guest_email` → `payment_review` | Enter valid guest email and shipping | `primary_path` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.guest_email__invalid_email__guest_email_invalid` | `guest_email` → `guest_email_invalid` | Submit malformed email `'buyer@'` | `input_validation` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.guest_email_invalid__correct_email__payment_review` | `guest_email_invalid` → `payment_review` | Correct email and click Continue | `input_validation` | `broken` | `friction` | `runtime+code` | [BUG-001](findings.md#bug-001-guest-checkout-continue-button-stays-permanently-disabled-after-correcting-an-invalid-email) |
| `tr.checkout.cart_populated__start_auth__auth_address_select` | `cart_populated` → `auth_address_select` | Proceed as authenticated customer | `primary_path` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.auth_address_select__use_existing__payment_review` | `auth_address_select` → `payment_review` | Select existing address and continue | `primary_path` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.auth_address_select__open_new__auth_new_address` | `auth_address_select` → `auth_new_address` | Click Add new address | `primary_path` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.auth_new_address__save__payment_review` | `auth_new_address` → `payment_review` | Save valid new address | `completion_persistence` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.auth_new_address__refresh_draft__auth_new_address` | `auth_new_address` → `auth_new_address` | Refresh mid-form or Back from Payment | `application_state` | `broken` | `friction` | `runtime+code` | [BUG-002](findings.md#bug-002-browser-back-or-page-reload-drops-entered-shipping-address-draft) |
| `tr.checkout.auth_new_address__cancel__cart_populated` | `auth_new_address` → `cart_populated` | Click Cancel with unsaved fields | `navigation` | `pass` | `friction` | `runtime+code` | [UX-001](findings.md#ux-001-canceling-the-new-address-form-discards-unsaved-input-silently-and-exits-back-to-cart) |
| `tr.checkout.payment_review__pay_success__confirmation` | `payment_review` → `confirmation` | Submit valid test card | `completion_persistence` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.payment_review__pay_declined__payment_declined` | `payment_review` → `payment_declined` | Submit declined test card | `failure_recovery` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.payment_declined__retry__confirmation` | `payment_declined` → `confirmation` | Update card and click Retry | `failure_recovery` | `pass` | `clean` | `runtime+code` | `-` |
| `tr.checkout.payment_declined__change_method__payment_method_crash` | `payment_declined` → `payment_method_crash` | Click Change payment method | `failure_recovery` | `dead_end` | `friction` | `runtime+code` | [BUG-003](findings.md#bug-003-changing-payment-method-after-a-declined-card-crashes-into-an-unrecoverable-dead-end) |
| `tr.checkout.payment_review__gateway_timeout__payment_timeout` | `payment_review` → `payment_timeout` | Payment gateway times out after 30s | `failure_recovery` | `unverified` | `not_evaluated` | `not_verified` | `-` |
| `tr.checkout.confirmation__refresh__confirmation` | `confirmation` → `confirmation` | Hard refresh confirmation page | `completion_persistence` | `pass` | `clean` | `runtime+code` | [BUG-005](findings.md#bug-005-refreshing-the-order-confirmation-page-triggers-a-duplicate-order-submission) *(Resolved)* |

## Exploration Queue & Boundaries

- **Pending queue items**: `1` (`q-timeout-sim` — simulate 30s payment gateway timeout via local fault-injection proxy)
- **Out of scope**: Live production payment charges, third-party Apple Pay sheet
- **Remaining unknowns**: Behavior when gateway drops TCP connection after 30 seconds
