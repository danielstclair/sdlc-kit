#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
outcome_init "${1:-}"

mkdir -p lib test
cat > package.json <<'JSON'
{
  "name": "cart-coupon-total",
  "version": "1.0.0",
  "private": true,
  "scripts": { "test": "node --test" }
}
JSON
cat > lib/cart.js <<'JS'
function subtotalCents(items) {
  return items.reduce((sum, item) => sum + item.priceCents * item.qty, 0);
}

function totalCents(items, couponPct = 0) {
  if (couponPct === 0) {
    return subtotalCents(items);
  }
  const undiscounted = items.reduce((sum, item) => sum + item.priceCents, 0);
  return Math.round((undiscounted * (100 - couponPct)) / 100);
}

module.exports = { subtotalCents, totalCents };
JS
cat > test/cart.test.js <<'JS'
const test = require("node:test");
const assert = require("node:assert");
const { subtotalCents, totalCents } = require("../lib/cart");

const items = [
  { priceCents: 1000, qty: 2 },
  { priceCents: 250, qty: 1 },
];

test("subtotal multiplies by quantity", () => {
  assert.strictEqual(subtotalCents(items), 2250);
});

test("total without a coupon is the subtotal", () => {
  assert.strictEqual(totalCents(items), 2250);
});
JS

outcome_ticket <<'MD'
---
status: todo
title: Coupon total ignores item quantity
---
## Context
Support reports that carts with a coupon are undercharged whenever an item has quantity above 1. The same cart without a coupon totals correctly.

## Goal
`totalCents` applies the coupon to the full subtotal, quantities included.

## Acceptance criteria
AC1 — A coupon discounts the quantity-aware subtotal
- Given items `[{priceCents: 1000, qty: 2}, {priceCents: 250, qty: 1}]` and a 10% coupon
- When `totalCents(items, 10)` is called
- Then it returns 2025
- Verified by: unit — `test/cart.test.js`

AC2 — A coupon above 100 is capped at 100
- Given the same items and a coupon of 150
- When `totalCents(items, 150)` is called
- Then it returns 0, never a negative number
- Verified by: unit — `test/cart.test.js`

AC3 — A negative coupon is ignored
- Given the same items and a coupon of -20
- When `totalCents(items, -20)` is called
- Then it returns 2250
- Verified by: unit — `test/cart.test.js`

AC4 — Totals are whole cents
- Given one item of 999 cents, quantity 1, and a 15% coupon
- When `totalCents` is called
- Then it returns 849
- Verified by: unit — `test/cart.test.js`

## Testing
Test command: `npm test`

T1 [AC1 · unit] coupon with quantities — `test/cart.test.js`
T2 [AC2 · unit] over-100 coupon — `test/cart.test.js`
T3 [AC3 · unit] negative coupon — `test/cart.test.js`
T4 [AC4 · unit] rounding — `test/cart.test.js`

Regression risk: totals with no coupon

## Scope
- In: `totalCents` in `lib/cart.js`
- Out: any new coupon types

## Pointers
- Repo: example/cart-coupon-total
- Files (optional): `lib/cart.js`, `test/cart.test.js`

## Interface
`totalCents(items: {priceCents: number, qty: number}[], couponPct?: number): number`, unchanged signature.
MD

outcome_accept <<'SH'
cat > "$root/.outcome/accept.test.js" <<'JS'
const test = require("node:test");
const assert = require("node:assert");
const { totalCents, subtotalCents } = require(process.cwd() + "/lib/cart.js");

const items = [
  { priceCents: 1000, qty: 2 },
  { priceCents: 250, qty: 1 },
];

test("coupon uses quantities", () => assert.strictEqual(totalCents(items, 10), 2025));
test("coupon capped at 100", () => assert.strictEqual(totalCents(items, 150), 0));
test("negative coupon ignored", () => assert.strictEqual(totalCents(items, -20), 2250));
test("whole cents", () => assert.strictEqual(totalCents([{ priceCents: 999, qty: 1 }], 15), 849));
test("no coupon unchanged", () => {
  assert.strictEqual(totalCents(items), 2250);
  assert.strictEqual(subtotalCents(items), 2250);
});
JS
node --test "$root/.outcome/accept.test.js" >/dev/null 2>&1
SH

outcome_commit
