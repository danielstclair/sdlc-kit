# sdlc: a Jira epic

Read from the `sdlc` dispatch table when the one argument is a bare Jira key whose issue type is `Epic`.

**Epic:** check the type with `acli jira workitem view <KEY> --fields issuetype --json | jq -r .fields.issuetype.name`. List its open children with `acli jira workitem search --jql "parent = <KEY> AND statusCategory != Done" --fields key,summary,status --json --paginate`, then ask (AskUserQuestion: "<KEY> is an epic with N open tickets: <keys>. Run them in parallel in factory mode?"; options `Factory mode (Recommended)`, `Factory mode, away`, `Just the epic`, `Stop`). Factory mode → Read [`factory.md`](factory.md) with the child keys as items (plus `--away` for the away option); this answer is the user's command. `Just the epic`, or no open children (say so) → the single-ticket run.
