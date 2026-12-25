#!/usr/bin/env bash
# prove-env.sh port            → prints a free local TCP port
# prove-env.sh scratch <DIR>   → creates <DIR>/.prove-it/ and git-excludes it, so a crashed prover leaves nothing to commit
# prove-env.sh home            → makes an empty temporary home folder and prints it
# prove-env.sh run <home> <command> [args…] → runs the command with that home instead of the user's; it and what it starts
#                                find no app opener or network tool (tailscale, …) on PATH. Local servers stay reachable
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
  home)
    mktemp -d /tmp/prove-home.XXXXXX
    ;;
  run)
    [ $# -ge 3 ] || { echo "usage: prove-env.sh run <home> <command> [args…]" >&2; exit 2; }
    home=$(cd "$2" && pwd -P)
    [ "$home" != "$(cd ~ && pwd -P)" ] || { echo "prove-env.sh: $2 is the user's own home" >&2; exit 2; }
    shift 2
    mkdir -p "$home/.blocked"
    for tool in open xdg-open tailscale tailscaled wg wg-quick networksetup ngrok cloudflared; do
      printf '#!/bin/sh\necho "%s is blocked in a proof" >&2\nexit 126\n' "$tool" > "$home/.blocked/$tool"
      chmod +x "$home/.blocked/$tool"
    done
    exec env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME \
      CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}" RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}" \
      HOME="$home" CFFIXED_USER_HOME="$home" PATH="$home/.blocked:$PATH" "$@"
    ;;
  *)
    echo "usage: prove-env.sh port | scratch <DIR> | home | run <home> <command> [args…]" >&2
    exit 2
    ;;
esac
