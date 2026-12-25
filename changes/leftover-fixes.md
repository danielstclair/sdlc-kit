### Fixed

- The factory reads more ways to write `Blocked by`: task list items, numbered items, `#8/#9`, and a line that names one issue it does not wait for.
- `follow-ups.sh split` counts the items of a list that is indented as a whole, so it no longer closes an issue whose items nobody judged.
- `/land` uses a branch that is checked out in a submodule, makes an emptied checkout again in the middle of a round, and leaves another checkout's registration alone.
