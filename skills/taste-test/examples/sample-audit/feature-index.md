# Feature Inventory

| Feature ID | Feature | Parent | User Goal | Entry Points | Roles / Prereqs | Audit Status | Journey |
|---|---|---|---|---|---|---|---|
| `feat.checkout` | Checkout | `-` | Complete an order as a guest or authenticated customer with accurate totals and payment confirmation | `/cart`, `/checkout` | Guest or authenticated buyer; staging Stripe sandbox | `audited` | [journey.md](features/checkout/journey.md) |

## Feature Detail Cards

### Checkout (`feat.checkout`)

- **User goals**: Complete an order with accurate totals, valid shipping details, and a durable order receipt.
- **Entry points**: `/cart` ("Proceed to Checkout"), direct `/checkout` URL.
- **Prerequisites**: Staging environment (`https://staging.shopflow.example.test`), Stripe test-mode sandbox, synthetic test accounts.
- **Available actions**: Apply promo code, proceed as guest or authenticated user, select/add/cancel shipping address, enter/retry/switch payment method, refresh confirmation.
- **Decision points**: Empty vs. populated cart; guest vs. authenticated; valid vs. invalid email; existing vs. new address; save vs. cancel vs. refresh; payment success vs. declined vs. timeout.
- **Dependencies**: Cart service, Address book API, Payment gateway sandbox.
- **Expected outcomes**: Order created once, promo discounts applied truthfully, validation and decline states recoverable (`documented` in Checkout PRD & Promotions Spec).
- **Completion states**: `st.checkout.confirmation` — order persisted, receipt survives reload, cart emptied.
- **Exit points**: Return to shopping (`st.checkout.catalog`), Cancel back to shipping/cart.
- **Potential failure states**: Malformed email, lost draft on refresh, declined card, payment timeout, promo mismatch.
- **Recovery paths**: Edit invalid email, retry declined card, switch payment method.
