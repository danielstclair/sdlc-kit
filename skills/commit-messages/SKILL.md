---
name: commit-messages
description: "Commit message format for sdlc-kit flows (`implement`, `deliver`) and ticket-keyed repos. Subject `[TICKET-123] <summary>`, lines ≤ 80 chars, blank line before the body. The repo's own convention wins."
---

# Commit messages

When the repo documents its own commit convention (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`), follow it instead.

## Rules

1. Read what is actually committed: `git diff --cached`. Describe every staged file, not only your latest edits.
2. Subject: `[KEY] <imperative summary>`. `KEY` is the ticket key (`PROJ-123`, Linear `ABC-12`, GitHub `GH-42`), taken from the argument or the branch name. No key anywhere → ask, or omit the brackets in a repo with no tickets. Unattended (inside an sdlc, stc-mode or agent-team away run): never ask; omit the brackets.
3. Every line ≤ 80 characters.
4. Body only when the change needs it. Blank line after the subject. Say why, then what. Bullets for several related changes. No first person.

## Example

```
[PROJ-2156] Fix race condition in order status updates

Two workers could read the same order version and both write, so the
later write silently dropped the earlier status. Updates now use a
compare-and-set on the version column.
```

## Check before committing

After committing, `git -C <dir> log -1 --format=%B | awk 'length > 80 { print NR": "length; bad=1 } END { exit bad }'` prints any line over the limit; fix with `git -C <dir> commit --amend -F -` before pushing.
