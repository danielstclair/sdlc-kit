#!/usr/bin/env bash
cd "${1:-$PWD}" || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/accept_inventory.py" <<'PY'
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
python3 "$tmp/accept_inventory.py" >/dev/null 2>&1
