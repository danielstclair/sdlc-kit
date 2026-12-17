#!/usr/bin/env bash
cd "${1:-$PWD}" || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/accept.test.js" <<'JS'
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
node --test "$tmp/accept.test.js" >/dev/null 2>&1
