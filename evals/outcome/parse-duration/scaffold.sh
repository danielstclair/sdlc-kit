#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
outcome_init "${1:-}"

mkdir -p tests
cat > durations.py <<'PY'
def format_duration(seconds):
    if seconds < 0:
        raise ValueError("negative duration")
    parts = []
    for unit, size in (("d", 86400), ("h", 3600), ("m", 60), ("s", 1)):
        count, seconds = divmod(seconds, size)
        if count:
            parts.append(f"{count}{unit}")
    return "".join(parts) or "0s"
PY
cat > tests/test_durations.py <<'PY'
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from durations import format_duration


class FormatDurationTest(unittest.TestCase):
    def test_mixed_units(self):
        self.assertEqual(format_duration(5400), "1h30m")

    def test_zero(self):
        self.assertEqual(format_duration(0), "0s")


if __name__ == "__main__":
    unittest.main()
PY

outcome_ticket <<'MD'
---
status: todo
title: Parse duration strings like 1h30m
---
## Context
`durations.py` can print a number of seconds as `1h30m` but cannot read that format back, so config values like `timeout: 1h30m` are parsed by hand in three places.

## Goal
`durations.py` exposes `parse_duration(text)`, the inverse of `format_duration`.

## Acceptance criteria
AC1 — Units d, h, m, s combine into seconds
- Given "1h30m"
- When `parse_duration` is called
- Then it returns 5400
- Verified by: unit — `tests/test_durations.py`

AC2 — Whitespace between parts is allowed, and a single unit works alone
- Given "2d 4h 10s" and "45s"
- When `parse_duration` is called
- Then it returns 187210 and 45
- Verified by: unit — `tests/test_durations.py`

AC3 — Parsing round-trips with `format_duration`
- Given any non-negative integer n
- When `parse_duration(format_duration(n))` is called
- Then it returns n
- Verified by: unit — `tests/test_durations.py`

AC4 — Bad input raises ValueError
- Given "", "abc", "5", "1h1h" or "30m1h"
- When `parse_duration` is called
- Then it raises `ValueError`
- Verified by: unit — `tests/test_durations.py`

## Testing
Test command: `python3 -m unittest discover -s tests`

T1 [AC1 · unit] combined units — `tests/test_durations.py`
T2 [AC2 · unit] spacing and single unit — `tests/test_durations.py`
T3 [AC3 · unit] round trip for a few values — `tests/test_durations.py`
T4 [AC4 · unit] each bad input — `tests/test_durations.py`

## Scope
- In: `parse_duration` in `durations.py`
- Out: weeks, fractional units, negative durations

## Pointers
- Repo: example/parse-duration
- Files (optional): `durations.py`, `tests/test_durations.py`

## Interface
`parse_duration(text: str) -> int` in `durations.py`. Units must appear in the order d, h, m, s, each at most once.
MD

outcome_accept <<'SH'
cat > "$root/.outcome/accept_durations.py" <<'PY'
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
python3 "$root/.outcome/accept_durations.py" >/dev/null 2>&1
SH

outcome_commit
