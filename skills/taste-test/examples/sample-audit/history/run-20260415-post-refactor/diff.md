# Audit Comparison Summary

- **Generated (UTC)**: `2026-12-23T13:34:14Z`
- **Coverage**: `94.1%` → `94.4%` (+0.3 pp)
- **Verified / In-Scope Transitions**: `16/17` → `17/18`
- **Healthy Transitions**: `13` → `13`
- **Failed Transitions**: `3` → `4`

## Regressions
- `tr.checkout.cart_populated__apply_promo__cart_populated` (checkout): `pass` → `regressed` — Apply promo code SAVE10 (BUG-004)

## Fixed Transitions
- `tr.checkout.confirmation__refresh__confirmation` (checkout): `broken` → `pass` — Hard refresh confirmation page

## Findings Delta
- **New**: BUG-002, BUG-004
- **Resolved**: BUG-005
- **Regressed**: BUG-004
- **Recurring**: BUG-001, BUG-003, UX-001

## Graph Changes by Feature
### `checkout`
- New states: None
- Removed states: None
- New transitions: tr.checkout.auth_new_address__refresh_draft__auth_new_address
- Removed transitions: None
- Changed transitions: 2
