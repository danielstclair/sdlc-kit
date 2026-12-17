#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
outcome_init "${1:-}"

mkdir -p lib test
cat > package.json <<'JSON'
{
  "name": "slugify-text",
  "version": "1.0.0",
  "private": true,
  "scripts": { "test": "node --test" }
}
JSON
cat > lib/text.js <<'JS'
function titleCase(input) {
  return input
    .split(/\s+/)
    .filter(Boolean)
    .map((word) => word[0].toUpperCase() + word.slice(1).toLowerCase())
    .join(" ");
}

module.exports = { titleCase };
JS
cat > test/text.test.js <<'JS'
const test = require("node:test");
const assert = require("node:assert");
const { titleCase } = require("../lib/text");

test("titleCase capitalizes each word", () => {
  assert.strictEqual(titleCase("hello  big world"), "Hello Big World");
});
JS

outcome_ticket <<'MD'
---
status: todo
title: Add slugify to lib/text.js
---
## Context
Blog post URLs are built by hand today and break on accents and punctuation. We want one helper that turns a title into a URL slug.

## Goal
`lib/text.js` exports `slugify(input)` that returns a URL-safe slug.

## Acceptance criteria
AC1 — Plain titles become lowercase, hyphen-separated slugs
- Given the title "Hello, World!"
- When `slugify` is called
- Then it returns "hello-world"
- Verified by: unit — `test/text.test.js`

AC2 — Accents are stripped, runs of separators collapse, ends are trimmed
- Given "  Crème   brûlée -- the *best*  "
- When `slugify` is called
- Then it returns "creme-brulee-the-best"
- Verified by: unit — `test/text.test.js`

AC3 — Slugs are at most 60 characters and never end in a hyphen
- Given a title longer than 60 characters
- When `slugify` is called
- Then the result is at most 60 characters long and does not end with "-"
- Verified by: unit — `test/text.test.js`

AC4 — Input with no letters or digits gives an empty string
- Given "!!!"
- When `slugify` is called
- Then it returns ""
- Verified by: unit — `test/text.test.js`

## Testing
Test command: `npm test`

T1 [AC1 · unit] punctuation and case — `test/text.test.js`
T2 [AC2 · unit] accents, repeated separators, trimming — `test/text.test.js`
T3 [AC3 · unit] truncation does not leave a trailing hyphen — `test/text.test.js`
T4 [AC4 · unit] only symbols — `test/text.test.js`

## Scope
- In: `slugify` in `lib/text.js`
- Out: wiring it into any page or route

## Pointers
- Repo: example/slugify-text
- Files (optional): `lib/text.js`, `test/text.test.js`

## Interface
`slugify(input: string): string` exported from `lib/text.js` next to `titleCase`.
MD

outcome_accept <<'SH'
cat > "$root/.outcome/accept.test.js" <<'JS'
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
node --test "$root/.outcome/accept.test.js" >/dev/null 2>&1
SH

outcome_commit
