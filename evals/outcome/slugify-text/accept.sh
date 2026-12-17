#!/usr/bin/env bash
cd "${1:-$PWD}" || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/accept.test.js" <<'JS'
const test = require("node:test");
const assert = require("node:assert");
const { slugify, titleCase } = require(process.cwd() + "/lib/text.js");

test("plain title", () => assert.strictEqual(slugify("Hello, World!"), "hello-world"));
test("accents and separators", () =>
  assert.strictEqual(slugify("  Crème   brûlée -- the *best*  "), "creme-brulee-the-best"));
test("digits kept", () => assert.strictEqual(slugify("Top 10 Tips"), "top-10-tips"));
test("symbols only", () => assert.strictEqual(slugify("!!!"), ""));
test("truncates without a trailing hyphen", () => {
  const out = slugify("word ".repeat(30));
  assert.ok(out.length <= 60 && out.length > 50, out);
  assert.ok(!out.endsWith("-"), out);
});
test("titleCase still works", () => assert.strictEqual(titleCase("a b"), "A B"));
JS
node --test "$tmp/accept.test.js" >/dev/null 2>&1
