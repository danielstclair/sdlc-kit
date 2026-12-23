# Findings: Checkout (`feat.checkout`)

Canonical JSON records live in [findings.json](../../findings.json). Evidence summaries live in [evidence/README.md](evidence/README.md).

---

### BUG-001: Guest checkout Continue button stays permanently disabled after correcting an invalid email

- **Stable issue ID**: `BUG-001`
- **Feature**: Checkout (`feat.checkout`)
- **Affected branch IDs**: `tr.checkout.guest_email_invalid__correct_email__payment_review`, `st.checkout.guest_email_invalid`
- **Classification**: `broken_branch`, `broken_recovery` (`functional`)
- **Severity**: `P1`
- **Confidence**: `high`
- **Verification method**: `runtime+code-confirmed`
- **Current status**: `Confirmed` *(first seen `run-20260401-baseline`)*
- **Reproduction frequency**: `always`

**Preconditions**
1. Unauthenticated session.
2. At least 1 in-stock item in cart.

**Exact reproduction steps**
1. Navigate to `/cart` and click **Proceed as guest**.
2. Enter malformed email `buyer@` and click **Continue**.
3. Observe inline validation error.
4. Edit the email field to `buyer@example.test` and attempt to click **Continue**.

**Expected behavior**
Entering a valid email clears the inline error and re-enables **Continue**.

**Basis for the expectation**
`documented` (Checkout PRD §2.1) and standard form validation recovery.

**Actual behavior**
**Continue** stays disabled indefinitely; the user must reload `/checkout` and re-enter details.

**User impact**
Guest buyers who make a single typo in their email cannot complete checkout without restarting.

**Supporting evidence**
- [evidence/README.md](evidence/README.md) — runtime trace confirming `disabled="true"` persists after valid input.

**Likely root cause**
`hasSubmittedError` boolean is set on invalid submit and never cleared in `onChange`.

**Relevant source files and line numbers**
- `src/features/checkout/GuestEmailForm.tsx:51-64`

**Recommended fix**
Derive button disabled state from live schema validation instead of a sticky `hasSubmittedError` flag.

**Acceptance criteria**
- [ ] Correcting an invalid guest email immediately clears the inline error and re-enables Continue.
- [ ] Clicking Continue advances to Payment Review with the corrected email.

**Suggested regression test**
Playwright test `checkout.guest-email-recovery.spec.ts`: submit invalid email, fix it, assert Continue is enabled and advances.

---

### BUG-002: Browser Back or page reload drops entered shipping address draft

- **Stable issue ID**: `BUG-002`
- **Feature**: Checkout (`feat.checkout`)
- **Affected branch IDs**: `tr.checkout.auth_new_address__refresh_draft__auth_new_address`, `st.checkout.auth_new_address`
- **Classification**: `lost_state`, `persistence_failure` (`functional`)
- **Severity**: `P2`
- **Confidence**: `high`
- **Verification method**: `runtime+code-confirmed`
- **Current status**: `New`
- **Reproduction frequency**: `always`

**Preconditions**
1. Authenticated user on `/checkout?step=shipping&mode=new` with 6 address fields filled.

**Exact reproduction steps**
1. Open `/checkout?step=shipping&mode=new` and fill Street, Apt, City, State, Postal Code, and Phone.
2. Reload the page (or advance to Payment and press browser Back to edit).

**Expected behavior**
Entered shipping draft fields persist across browser Back navigation and reload.

**Basis for the expectation**
`documented` (Checkout PRD §3.2 Draft Retention).

**Actual behavior**
All 6 fields reset to empty strings on remount.

**User impact**
Users double-checking details or recovering from a mobile reload lose all entered address information.

**Supporting evidence**
- [evidence/README.md](evidence/README.md) — runtime trace of 6 fields resetting after reload.

**Likely root cause**
`AddressForm` keeps form state strictly in local React `useState` instead of the checkout session draft store.

**Relevant source files and line numbers**
- `src/features/checkout/AddressForm.tsx:15-34`

**Recommended fix**
Persist draft fields in `sessionStorage` keyed by cart ID and clear only on Save or explicit Discard.

**Acceptance criteria**
- [ ] Reloading `/checkout?step=shipping&mode=new` restores all typed address fields.
- [ ] Navigating Back from Payment retains entered shipping fields.

**Suggested regression test**
Playwright test `checkout.address-draft-persistence.spec.ts`: fill address, reload, assert values persist.

---

### BUG-003: Changing payment method after a declined card crashes into an unrecoverable dead end

- **Stable issue ID**: `BUG-003`
- **Feature**: Checkout (`feat.checkout`)
- **Affected branch IDs**: `tr.checkout.payment_declined__change_method__payment_method_crash`, `st.checkout.payment_method_crash`
- **Classification**: `dead_end`, `broken_recovery` (`functional`)
- **Severity**: `P1`
- **Confidence**: `high`
- **Verification method**: `runtime+code-confirmed`
- **Current status**: `Confirmed` *(first seen `run-20260401-baseline`)*
- **Reproduction frequency**: `always`

**Preconditions**
1. Reached `/checkout?step=payment`.
2. Submitted a declined test card.

**Exact reproduction steps**
1. On Payment Review, enter a declined test card and click **Pay**.
2. When the decline banner appears, click **Change payment method**.

**Expected behavior**
Re-renders the payment method selector while preserving shipping and cart state.

**Basis for the expectation**
`documented` (Checkout PRD §4.3 Payment Decline Recovery).

**Actual behavior**
Throws `TypeError: Cannot read properties of null (reading 'clientSecret')`, unmounts the payment section, and leaves no Back or Cancel button.

**User impact**
Buyers whose primary card is declined cannot switch to another card or PayPal without losing their session.

**Supporting evidence**
- [evidence/README.md](evidence/README.md) — console stack trace at `PaymentStep.tsx:112` and dead-end DOM snapshot.

**Likely root cause**
`changeMethod` clears `paymentIntent` state before unmounting the Stripe Elements consumer.

**Relevant source files and line numbers**
- `src/features/checkout/PaymentStep.tsx:108-121`

**Recommended fix**
Unmount/reset the payment element cleanly before clearing `paymentIntent`, and keep a Back to Shipping link outside the payment error boundary.

**Acceptance criteria**
- [ ] Clicking Change payment method after a decline opens the payment selector with zero console errors.
- [ ] Selecting an alternate payment method completes checkout cleanly.

**Suggested regression test**
Playwright test `checkout.decline-switch-method.spec.ts`: decline card, switch method, complete with valid card.

---

### BUG-004: Promo code SAVE10 displays a success toast without reducing the order total (regression)

- **Stable issue ID**: `BUG-004`
- **Feature**: Checkout (`feat.checkout`)
- **Affected branch IDs**: `tr.checkout.cart_populated__apply_promo__cart_populated`, `st.checkout.cart_populated`
- **Classification**: `false_success`, `broken_branch`, `inconsistent_state` (`functional`)
- **Severity**: `P1`
- **Confidence**: `high`
- **Verification method**: `runtime+code-confirmed`
- **Current status**: `Regressed` *(passed in `run-20260401-baseline`; broke in v2.5.0)*
- **Reproduction frequency**: `always`

**Preconditions**
1. Populated cart with subtotal `$120.00`.
2. Release `v2.5.0` pricing refactor deployed.

**Exact reproduction steps**
1. Add `$120.00` of eligible items to cart.
2. Enter promo code `SAVE10` and click **Apply**.
3. Inspect the toast message, cart total, and total carried to Payment Review.

**Expected behavior**
Applies a 10% discount (`-$12.00`) and updates cart and payment totals to `$108.00`.

**Basis for the expectation**
`documented` (Promotions Spec §1.2) and verified passing behavior in `run-20260401-baseline`.

**Actual behavior**
UI displays green toast `"Promo SAVE10 applied"` while total stays `$120.00` in both cart and payment.

**User impact**
Customers believe a 10% discount was applied and are silently overcharged at checkout.

**Supporting evidence**
- [evidence/README.md](evidence/README.md) — HTTP 200 payload with `appliedPromos` vs unchanged `$120.00` UI total.

**Likely root cause**
The `v2.5.0` pricing selector reads `cart.discounts` instead of `cart.appliedPromos` returned by `POST /api/cart/promo`.

**Relevant source files and line numbers**
- `src/stores/pricingSelector.ts:38-46`

**Recommended fix**
Read `cart.appliedPromos` in `calculateOrderTotal()` and verify the updated server total before showing the applied toast.

**Acceptance criteria**
- [ ] Applying `SAVE10` updates both cart and payment total from `$120.00` to `$108.00`.
- [ ] Discount persists across reload and appears on the final order receipt.

**Suggested regression test**
Playwright test `checkout.promo-code-total.spec.ts`: apply `SAVE10`, assert `$108.00` in cart, payment, and receipt.

---

### BUG-005: Refreshing the order confirmation page triggers a duplicate order submission

- **Stable issue ID**: `BUG-005`
- **Feature**: Checkout (`feat.checkout`)
- **Affected branch IDs**: `tr.checkout.confirmation__refresh__confirmation`
- **Classification**: `duplicate_action`, `broken_branch` (`functional`)
- **Severity**: `P0`
- **Confidence**: `high`
- **Verification method**: `runtime+code-confirmed`
- **Current status**: `Resolved` *(verified fixed in `run-20260415-post-refactor`)*
- **Reproduction frequency**: `always` *(prior to v2.5.0)*

**Preconditions**
1. Completed checkout at `/orders/ORD-1042`.

**Exact reproduction steps**
1. Complete checkout to reach `/orders/ORD-1042`.
2. Press browser Reload and inspect network traffic.

**Expected behavior**
Reload issues only read-only `GET /api/orders/ORD-1042` and creates no duplicate order.

**Basis for the expectation**
`documented` (Order Idempotency Spec §1).

**Actual behavior**
Verified fixed in `v2.5.0`: Reload triggers `GET /api/orders/ORD-1042` only and zero `POST` requests.

**User impact**
Previously risked duplicate charges and shipments; now resolved.

**Supporting evidence**
- [evidence/README.md](evidence/README.md) — v2.5.0 network trace showing single GET request.

**Likely root cause**
Previously called `finalizeOrder()` on confirmation mount; moved to Pay submit with server-side idempotency key in `v2.5.0`.

**Relevant source files and line numbers**
- `src/pages/OrderConfirmationPage.tsx:18-29`

**Recommended fix**
Already applied and verified against acceptance criteria.

**Acceptance criteria**
- [x] Refreshing `/orders/<id>` issues only `GET /api/orders/<id>` and zero `POST` requests.
- [x] Order count in database remains 1.

**Suggested regression test**
Playwright test `checkout.confirmation-refresh-idempotent.spec.ts`.

---

### UX-001: Canceling the New Address form discards unsaved input silently and exits back to Cart

- **Stable issue ID**: `UX-001`
- **Feature**: Checkout (`feat.checkout`)
- **Affected branch IDs**: `tr.checkout.auth_new_address__cancel__cart_populated`, `st.checkout.auth_new_address`
- **Classification**: `unnecessary_friction`, `confusing_navigation`, `lack_of_user_control` (`ux`)
- **Severity**: `P2`
- **Confidence**: `high`
- **Verification method**: `runtime+code-confirmed`
- **Current status**: `Confirmed` *(first seen `run-20260401-baseline`)*
- **Reproduction frequency**: `always`

**Preconditions**
1. Authenticated user on shipping step.
2. New Address form opened with partial input typed.

**Exact reproduction steps**
1. From shipping step, click **Add new address**.
2. Fill Street, City, and Postal Code.
3. Click **Cancel**.

**Expected behavior**
Warns before discarding non-empty input and returns to the saved-address selector on the shipping step.

**Basis for the expectation**
`ux-standard` (Nielsen #3 User Control and Freedom; Nielsen #5 Error Prevention).

**Actual behavior**
Silently wipes all fields with zero confirmation and navigates all the way back to `/cart`.

**User impact**
Users lose typed address data unexpectedly and are forced to restart checkout from the cart screen.

**Supporting evidence**
- [evidence/README.md](evidence/README.md) — navigation trace from `/checkout?step=shipping&mode=new` to `/cart`.

**Likely root cause**
Cancel button links directly to `/cart` instead of toggling `mode=select`, and performs no dirty-form check.

**Relevant source files and line numbers**
- `src/features/checkout/AddressForm.tsx:92-99`

**Recommended fix**
Route Cancel back to `/checkout?step=shipping` and show a lightweight `"Discard unsaved address?"` prompt when fields are dirty.

**Acceptance criteria**
- [ ] Clicking Cancel with unsaved input prompts before discarding.
- [ ] Confirming discard returns to the shipping address selector, not `/cart`.

**Suggested regression test**
Playwright test `checkout.new-address-cancel.spec.ts`.
