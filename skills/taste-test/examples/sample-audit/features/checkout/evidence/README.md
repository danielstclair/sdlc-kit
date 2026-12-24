# Checkout Audit Evidence Index

All runtime artifacts below were sanitized to remove auth tokens, session cookies, and real customer PII (synthetic email `buyer@example.test` and Stripe test card ending in `4242` only).

- `BUG-001` — Runtime trace confirming `Continue` button remains `disabled="true"` after changing `buyer@` to `buyer@example.test` on `GuestEmailForm.tsx:51-64`.
- `BUG-002` — Runtime trace showing 6 populated fields on `/checkout?step=shipping&mode=new` reset to `""` after browser Reload.
- `BUG-003` — Console log `TypeError: Cannot read properties of null (reading 'clientSecret')` at `PaymentStep.tsx:112` leaving blank payment container with no Back/Cancel control.
- `BUG-004` — Network trace showing `POST /api/cart/promo` HTTP 200 `{ "appliedPromos": [{ "code": "SAVE10", "amountCents": 1200 }] }` followed by UI total remaining `$120.00` while toast displays `"Promo SAVE10 applied"`.
- `BUG-005` — Network trace on v2.5.0 confirming hard reload of `/orders/ORD-1042` issues single `GET /api/orders/ORD-1042` and zero `POST` requests.
- `UX-001` — Navigation trace confirming Cancel from `/checkout?step=shipping&mode=new` redirects directly to `/cart` with no confirmation modal when form is dirty.
