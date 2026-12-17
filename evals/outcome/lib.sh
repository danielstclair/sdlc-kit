#!/usr/bin/env bash

outcome_init() {
  OUTCOME_WS="${1:-$PWD}"
  mkdir -p "$OUTCOME_WS"
  cd "$OUTCOME_WS" || exit 1
  git init -q -b main
  git config user.email "outcome@example.invalid"
  git config user.name "outcome"
  mkdir -p .sdlc/tickets .claude .outcome
  printf '{"tracker": "file"}\n' > .claude/sdlc.json
  printf '.outcome/\n' >> .git/info/exclude
}

outcome_ticket() {
  cat > .sdlc/tickets/LOCAL-1.md
}

outcome_accept() {
  {
    cat <<'HEADER'
#!/usr/bin/env bash
set -u
root="$(pwd)"
base="$(cat "$root/.outcome/base")"
target="$root"
if [ "$(git rev-parse HEAD)" = "$base" ] && [ -z "$(git status --porcelain)" ]; then
  branch="$(git for-each-ref --sort=-committerdate --format='%(refname:short)' refs/heads \
    | while read -r b; do [ "$(git rev-parse "$b")" != "$base" ] && git merge-base --is-ancestor "$base" "$b" && echo "$b" && break; done)"
  if [ -n "$branch" ]; then
    tmp="$(mktemp -d)"
    trap 'git -C "$root" worktree remove --force "$tmp/w" >/dev/null 2>&1; rm -rf "$tmp"' EXIT
    git worktree add -q --detach "$tmp/w" "$branch" || exit 1
    target="$tmp/w"
  fi
fi
cd "$target" || exit 1
HEADER
    cat
  } > .outcome/accept.sh
  chmod +x .outcome/accept.sh
}

outcome_commit() {
  git add -A
  git commit -q -m "Initial commit"
  git rev-parse HEAD > .outcome/base
}
