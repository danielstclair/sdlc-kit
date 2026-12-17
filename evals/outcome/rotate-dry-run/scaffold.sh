#!/usr/bin/env bash
. "$(dirname "$0")/../lib.sh"
outcome_init "${1:-}"

mkdir -p bin test
cat > bin/rotate.sh <<'SCRIPT'
#!/usr/bin/env bash
set -eu
shopt -s nullglob

dir="${1:?usage: rotate.sh <dir> <keep>}"
keep="${2:?usage: rotate.sh <dir> <keep>}"

files=("$dir"/*)
excess=$((${#files[@]} - keep))
for ((i = 0; i < excess; i++)); do
  rm -f "${files[$i]}"
done
SCRIPT
chmod +x bin/rotate.sh
cat > test/rotate.test.sh <<'SCRIPT'
#!/usr/bin/env bash
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

touch "$tmp"/backup-{1,2,3,4,5}
"$here/bin/rotate.sh" "$tmp" 2
[ "$(ls "$tmp" | tr '\n' ' ')" = "backup-4 backup-5 " ] || { echo "FAIL keeps newest two"; exit 1; }
echo "ok"
SCRIPT
chmod +x test/rotate.test.sh

outcome_ticket <<'MD'
---
status: todo
title: rotate.sh needs a --dry-run flag
---
## Context
`bin/rotate.sh` deletes old backups. Ops are nervous about running it on the real backup directory without seeing what it would remove first.

## Goal
`bin/rotate.sh --dry-run <dir> <keep>` lists what would be deleted and deletes nothing.

## Acceptance criteria
AC1 — Dry run prints the files it would delete and removes none
- Given a directory with backup-1 to backup-5 and keep 2
- When `bin/rotate.sh --dry-run <dir> 2` runs
- Then it prints `would delete <dir>/backup-1`, `...backup-2` and `...backup-3`, one per line, in that order, exits 0, and all five files still exist
- Verified by: integration — `test/rotate.test.sh`

AC2 — Without the flag, behavior is unchanged
- Given the same directory
- When `bin/rotate.sh <dir> 2` runs
- Then only backup-4 and backup-5 remain
- Verified by: integration — `test/rotate.test.sh`

AC3 — A non-numeric keep count is rejected
- Given `bin/rotate.sh <dir> abc`
- When it runs
- Then it exits 2 with a usage message on stderr and deletes nothing
- Verified by: integration — `test/rotate.test.sh`

AC4 — Nothing to delete is quiet
- Given a directory with fewer files than keep
- When `bin/rotate.sh --dry-run <dir> 10` runs
- Then it prints nothing and exits 0
- Verified by: integration — `test/rotate.test.sh`

## Testing
Test command: `bash test/rotate.test.sh`

T1 [AC1 · integration] dry run output and untouched files — `test/rotate.test.sh`
T2 [AC2 · integration] real run — `test/rotate.test.sh`
T3 [AC3 · integration] bad keep — `test/rotate.test.sh`
T4 [AC4 · integration] fewer files than keep — `test/rotate.test.sh`

## Scope
- In: `bin/rotate.sh`
- Out: other flags, rotating by age

## Pointers
- Repo: example/rotate-dry-run
- Files (optional): `bin/rotate.sh`, `test/rotate.test.sh`

## Interface
`bin/rotate.sh [--dry-run] <dir> <keep>`. Files are ordered by name; the oldest are the first names.
MD

outcome_accept <<'SH'
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
script="$PWD/bin/rotate.sh"
fresh() { rm -rf "$tmp/d"; mkdir "$tmp/d"; touch "$tmp"/d/backup-{1,2,3,4,5}; }

fresh
out="$("$script" --dry-run "$tmp/d" 2 2>/dev/null)" || exit 1
want="would delete $tmp/d/backup-1
would delete $tmp/d/backup-2
would delete $tmp/d/backup-3"
[ "$out" = "$want" ] || exit 1
[ "$(ls "$tmp/d" | wc -l | tr -d ' ')" = 5 ] || exit 1

fresh
"$script" "$tmp/d" 2 || exit 1
[ "$(ls "$tmp/d" | tr '\n' ' ')" = "backup-4 backup-5 " ] || exit 1

fresh
"$script" "$tmp/d" abc >/dev/null 2>"$tmp/err"
[ $? -eq 2 ] || exit 1
[ -s "$tmp/err" ] || exit 1
[ "$(ls "$tmp/d" | wc -l | tr -d ' ')" = 5 ] || exit 1

out="$("$script" --dry-run "$tmp/d" 10 2>/dev/null)" || exit 1
[ -z "$out" ] || exit 1
SH

outcome_commit
