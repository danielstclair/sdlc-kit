#!/usr/bin/env bash
# Usage: taste-test.sh <init|validate|coverage|render|html|diff|snapshot> [args...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 -I "$SCRIPT_DIR/audit_tool.py" "$@"
