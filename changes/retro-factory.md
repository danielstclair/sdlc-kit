### Added
- `/sdlc decide on|off`: the factory takes its open choices to the consultant before it asks you. Off by default, twice per run at most, and a question there does not count towards the three that drain the factory. Permissions change only through switches you type: `/sdlc tell` refuses text that grants the factory more freedom, and the factory's own session can't switch anything on.
- When Claude Code refuses the factory's merge step, you are notified once with the exact line to type, and `/sdlc status` and the dashboard show since when merging is blocked.
- The factory holds a ticket while a running run or an unmerged PR of one changes one of the same files. A stopped run holds files only while it has work, and never holds the ticket it waits for.
- A factory run that waits for your answer or for another ticket gives its slot back and goes on later with its notes, the findings of the expediter included.
- A factory run cut off by the usage limit goes on by itself after the reset, in a batch too, and nothing new starts before it. It waits for a reset days ahead too. A run cut off three times while others get through asks you, and a limit without a reset time is told once. `/sdlc on` lifts the pause.
- `/sdlc off` prints a summary: rounds, failed full checks, waiting time and open questions.
- `board.sh add` puts an issue on the GitHub Projects board.

### Changed
- The factory files the parts of a split ticket without a question only when their acceptance criteria are exactly those of the ticket; otherwise it asks about the difference, and files that plan only after your `yes <number>` for it.
- The scoper also judges size by files and screens (over about 25 files means split), stops at a question it already asked, and never runs tools that reach the network or an installed app.
