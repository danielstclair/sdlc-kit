### Changed
- The run guards and the merge gate match a command's parsed words, not its text: a merge, push, rebase or PR create named only inside a quoted message, an `echo` or a `grep` pattern is no longer denied.
- During a run, a Bash command that leaves the repo with `cd <dir outside any repo> && …` is checked against the run of the session's working directory.

### Fixed
- The run guards and the merge gate no longer miss `gh -R <repo> pr merge`, `gh pr --repo <repo> merge`, tabs or a line continuation between words, a quoted `gh`, a git alias given with `-c alias.<name>=…`, a quoted refspec such as `'HEAD:main'`, or a combined short flag such as `-uf`.
- A run can no longer write, move or remove the guard switches (`$SDLC_KIT_HOME/guards`) or its markers in `/tmp/sdlc-guard` from Bash (`rm`, `mv`, `cp`, `tee`, `truncate`, `sed -i`, a redirect, `find -delete`); the kit's own scripts (`run.sh finish`, `away.sh off`, `guards.sh on`) still do.
