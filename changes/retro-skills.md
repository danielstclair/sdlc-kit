### Added

- `"worktree": {"env_files": false}` in a repo's sdlc config says there are no env files to copy, so setting up a worktree never searches for `.env*` files.
- The self-review's Spec reviewer and the expediter both try a short list of cases on every change: two of the same thing, a different order, none, already finished, and half-typed text when the screen closes.
- The prover starts what it tests with a temporary home folder (`prove-env.sh home` and `run`), and never runs the installed app or network tools such as Tailscale.
- `deliver` and `/sdlc pick follow-ups` put the follow-up issues they open on the repo's GitHub project board, when it has one.
- The asks ledger closes an approval of only a merge or push by itself once every PR it targets is merged or closed (`asks.sh settle`, after a resume or compaction and in `release`). `asks.sh check` still reads it, so a reopened PR is held to the same conditions.

### Changed

- An unattended run resolves a merge conflict with the base branch when both changes can stand, then tests and reviews the result again. It stops only when they can't.
- The expediter names every search that failed, and what it leaves unchecked, instead of treating it as no match. The factory shows it next to the number of findings.
- The prover reports after 60 minutes what is proven and what isn't. A partial proof is never a pass: an unattended run ends needing you, with the unproven criteria named.
- `land`, and the local checks it runs, ignore untracked system files (`.DS_Store`, `Thumbs.db`, `desktop.ini`) and name every other file that holds a PR up.
- Review fixes follow the repo's changelog convention: a fragment where it keeps them, never the changelog itself.
- The asks ledger lists prohibitions and constraints first. Sessions that write to it at the same moment no longer lose an ask.
- During a run the guard also refuses to switch the factory, `merge`, `decide` or `triage` on in other spellings, from another directory, or by writing the switch files.
- A push the guard refuses for its form, such as one chained with other commands, is answered with the exact single command to run instead. It names a worktree only when the push came from that run's own.
