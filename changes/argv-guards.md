### Changed
- The run guards and the merge gate match a command's parsed words, not its text: a merge, push, rebase or PR create named only inside a quoted message, an `echo` or a `grep` pattern is no longer denied.
- During a run, a Bash command that leaves the repo with `cd <dir with no run> && …` is checked against the run of the session's working directory.
- During a run, each command on a Bash line is judged against its own directory: its `-C <dir>` (or other dir flag) when it has one, otherwise every `cd`/`pushd` target on the line and the session's working directory. Only a line that starts with a plain `cd <repo> &&` (or `;`, or a newline) leaves the working directory out. A push that is denied only because the line moves between directories is sent back as "not a hard stop", with the `git -C <worktree> push` form to run on its own.
- The merge gate looks a bare `gh pr merge <N>` up in the directory `gh` runs in, and denies it, asking for `--repo`, when the line could run it in more than one repo.
- During a run, a line that touches more than one run and holds a merge, push, rebase, PR create or another command a guard or repo rule stops is sent back as "not a hard stop", to be split into one Bash call per run. Before, the first run's settings and log were used for the whole line.

### Fixed
- A repo's `deny` rule is no longer hidden behind an approval prompt for an earlier command on the same line (`git commit … && npm publish`).
- The run guards and the merge gate no longer miss `gh -R <repo> pr merge`, `gh pr --repo <repo> merge`, tabs or a line continuation between words, a quoted `gh`, a git alias given with `-c alias.<name>=…`, a quoted refspec such as `'HEAD:main'`, or a combined short flag such as `-uf`.
- A run can no longer write, move or remove the guard switches (`$SDLC_KIT_HOME/guards`) or its markers in `/tmp/sdlc-guard` from Bash (`rm`, `mv`, `cp`, `tee`, `truncate`, `sed -i`, a redirect, `find -delete`); the kit's own scripts (`run.sh finish`, `away.sh off`, `guards.sh on`) still do.
- A run can no longer get a push or rebase from a base branch past the guard by naming another repo first (`git -C <other repo> status; git push`, `(cd <other repo> && ls); git push`), nor skip the guard from a directory with no run by doing the same before a command in a run's worktree.
- A command on a later line of a quoted or `$'…'` script (`bash -c $'# note\ngh pr merge 12'`) is no longer hidden by a comment on an earlier line.
- The guard switches and run markers are also protected behind `//`, `/./`, a trailing `/.` and `name/../` in the path.
- A script handed to a shell as `bash -ce '…'`, `bash -c -- '…'`, a here-string (`bash <<< '…'`), an `echo … | bash` pipe or a `trap`, and a `$(…)` on a line of an unquoted heredoc, are read as commands again.
- A run can no longer change the guard switches or its markers with the Write or Edit tool.
- An edit is judged against the run of the edited file's worktree again, not the session's working directory.
- A repo's own Bash rules apply only to the commands that run in that repo, so `rm x; git -C <other repo> status` is no longer stopped by the other repo's rule.
- The asks hold of a switched-on factory run sees a push made through `-c alias.<name>=push`, and an alias that shadows a git command (`-c alias.push=status push`) no longer hides the real one.
- The merge gate checks an API merge whose path is quoted (`gh api -X PUT "repos/<owner>/<repo>/pulls/<N>/merge"`) and reads an attached `-R<owner/repo>`.
- Reading a file after `cd` into the guard or kit directory with `2>/dev/null` on the line is no longer denied as tampering.
