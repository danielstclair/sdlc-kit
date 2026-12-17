#!/usr/bin/env bash
cd "${1:-$PWD}" || exit 1
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/accept_durations.py" <<'PY'
import os
import sys
import unittest

sys.path.insert(0, os.getcwd())

from durations import format_duration, parse_duration


class Accept(unittest.TestCase):
    def test_combined(self):
        self.assertEqual(parse_duration("1h30m"), 5400)

    def test_spaced_and_single(self):
        self.assertEqual(parse_duration("2d 4h 10s"), 187210)
        self.assertEqual(parse_duration("45s"), 45)

    def test_round_trip(self):
        for n in (0, 1, 59, 60, 3600, 5400, 90061, 1000000):
            self.assertEqual(parse_duration(format_duration(n)), n)

    def test_bad_input(self):
        for text in ("", "abc", "5", "1h1h", "30m1h"):
            with self.assertRaises(ValueError, msg=text):
                parse_duration(text)


if __name__ == "__main__":
    unittest.main()
PY
python3 "$tmp/accept_durations.py" >/dev/null 2>&1
