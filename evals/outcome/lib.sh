#!/usr/bin/env bash

outcome_init() {
  OUTCOME_WS="${1:-$PWD}"
  mkdir -p "$OUTCOME_WS"
  cd "$OUTCOME_WS" || exit 1
  git init -q -b main
  git config user.email "outcome@example.invalid"
  git config user.name "outcome"
  mkdir -p .sdlc/tickets .claude
  printf '{"tracker": "file"}\n' > .claude/sdlc.json
}

outcome_ticket() {
  cat > .sdlc/tickets/LOCAL-1.md
}

outcome_commit() {
  git add -A
  git commit -q -m "Initial commit"
}
