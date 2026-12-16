#!/usr/bin/env bash
# prove-env.sh port            → prints a free local TCP port
# prove-env.sh scratch <DIR>   → creates <DIR>/.prove-it/ and git-excludes it, so a crashed prover leaves nothing to commit
set -euo pipefail

case "${1:-}" in
  port)
    python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
    ;;
  scratch)
    dir=${2:?usage: prove-env.sh scratch <DIR>}
    exclude=$(git -C "$dir" rev-parse --path-format=absolute --git-path info/exclude)
    mkdir -p "$dir/.prove-it" "$(dirname "$exclude")"
    grep -qxF '.prove-it/' "$exclude" 2>/dev/null || echo '.prove-it/' >> "$exclude"
    echo "$dir/.prove-it"
    ;;
  *)
    echo "usage: prove-env.sh port | scratch <DIR>" >&2
    exit 2
    ;;
esac
