# sdlc: asks, the less common calls

Read from [`sdlc` § Asks](SKILL.md#asks) before meeting a condition, allowing what a prohibition leaves to the user, excepting the factory, or closing an ask. Recording, the check before a gate action and the resume rule are in `SKILL.md`.

- **Meet** a condition only with evidence for that target at its current head: `asks.sh meet <id> <n> <owner/repo#N> --sha <head> --evidence "<what proved it>"`. A new push makes it unmet again.
- **Allow** what a prohibition leaves to the user ("never push unless I ask") when they ask for it: `asks.sh allow <id> <action> <target> --sha <head> --evidence "<their words>"`. It covers that action on that target only; a flat prohibition is refused.
- **Except the factory** when the user lets factory runs do what a prohibition forbids: `asks.sh except-factory <id> --evidence "<their words>"`. It covers runs of the switched-on factory only, through `asks.sh check … --factory <KEY>`: pushing the run's own branch, and merging its own PR into the default branch by `run.sh merge`, once the local checks and a review by the factory passed at that commit. Everywhere else the prohibition stands.
- **Close** with `asks.sh satisfy <id> --evidence …`, or `withdraw` when the user takes it back (their words as evidence). Approvals of only a merge or push whose targets are all merged or closed PRs close by themselves: `asks.sh settle` runs in the background at a resume or compaction, and in `release`. Never settle anything else by judgment.
