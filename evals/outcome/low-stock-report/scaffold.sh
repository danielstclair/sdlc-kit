#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
outcome_init "${1:-}"

mkdir -p tests
cat > inventory.py <<'PY'
def low_stock(items, threshold):
    return [item for item in items if item["qty"] < threshold]


def restock(items, name, amount):
    for item in items:
        if item["name"] == name:
            item["qty"] += amount
            return item
    raise KeyError(name)
PY
cat > tests/test_inventory.py <<'PY'
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from inventory import low_stock, restock


class InventoryTest(unittest.TestCase):
    def test_low_stock_below_threshold(self):
        items = [{"name": "bolt", "qty": 2}, {"name": "nut", "qty": 50}]
        self.assertEqual([i["name"] for i in low_stock(items, 10)], ["bolt"])

    def test_restock_adds(self):
        items = [{"name": "bolt", "qty": 2}]
        self.assertEqual(restock(items, "bolt", 5)["qty"], 7)

    def test_restock_unknown(self):
        with self.assertRaises(KeyError):
            restock([], "bolt", 1)


if __name__ == "__main__":
    unittest.main()
PY

outcome_ticket <<'MD'
---
status: todo
title: Low-stock report misses items at the threshold and is unordered
---
## Context
The warehouse low-stock report is built from `inventory.low_stock`. Items sitting exactly at the reorder threshold never show up, and the list comes back in storage order, so the most urgent items are buried. Some imported rows also have `qty` set to `None` and crash the report.

## Goal
`low_stock` returns every item at or below the threshold, most urgent first, without crashing on missing quantities.

## Acceptance criteria
AC1 — Items exactly at the threshold are included
- Given an item with qty 10 and threshold 10
- When `low_stock(items, 10)` is called
- Then that item is in the result
- Verified by: unit — `tests/test_inventory.py`

AC2 — Results are ordered by qty ascending, then name
- Given items bolt(5), anvil(5), nut(1)
- When `low_stock(items, 10)` is called
- Then the names come back as nut, anvil, bolt
- Verified by: unit — `tests/test_inventory.py`

AC3 — Items with qty None are skipped
- Given an item whose qty is `None`
- When `low_stock` is called
- Then it does not raise and the item is not in the result
- Verified by: unit — `tests/test_inventory.py`

AC4 — The input list is not modified
- Given a list of items
- When `low_stock` is called
- Then the list keeps its original order
- Verified by: unit — `tests/test_inventory.py`

## Testing
Test command: `python3 -m unittest discover -s tests`

T1 [AC1 · unit] boundary — `tests/test_inventory.py`
T2 [AC2 · unit] ordering with a tie — `tests/test_inventory.py`
T3 [AC3 · unit] None qty — `tests/test_inventory.py`
T4 [AC4 · unit] input order preserved — `tests/test_inventory.py`

Regression risk: `restock`

## Scope
- In: `low_stock` in `inventory.py`
- Out: changing the item shape

## Pointers
- Repo: example/low-stock-report
- Files (optional): `inventory.py`, `tests/test_inventory.py`

## Interface
`low_stock(items: list[dict], threshold: int) -> list[dict]`, unchanged signature. Each item has `name` and `qty`.
MD

outcome_accept <<'SH'
cat > "$root/.outcome/accept_inventory.py" <<'PY'
import os
import sys
import unittest

sys.path.insert(0, os.getcwd())

from inventory import low_stock, restock


class Accept(unittest.TestCase):
    def test_boundary(self):
        items = [{"name": "a", "qty": 10}, {"name": "b", "qty": 11}]
        self.assertEqual([i["name"] for i in low_stock(items, 10)], ["a"])

    def test_ordering(self):
        items = [
            {"name": "bolt", "qty": 5},
            {"name": "anvil", "qty": 5},
            {"name": "nut", "qty": 1},
            {"name": "big", "qty": 99},
        ]
        self.assertEqual([i["name"] for i in low_stock(items, 10)], ["nut", "anvil", "bolt"])

    def test_none_qty(self):
        items = [{"name": "ghost", "qty": None}, {"name": "bolt", "qty": 1}]
        self.assertEqual([i["name"] for i in low_stock(items, 10)], ["bolt"])

    def test_input_untouched(self):
        items = [{"name": "z", "qty": 3}, {"name": "a", "qty": 1}]
        low_stock(items, 10)
        self.assertEqual([i["name"] for i in items], ["z", "a"])

    def test_restock_kept(self):
        self.assertEqual(restock([{"name": "x", "qty": 1}], "x", 2)["qty"], 3)


if __name__ == "__main__":
    unittest.main()
PY
python3 "$root/.outcome/accept_inventory.py" >/dev/null 2>&1
SH

outcome_commit
