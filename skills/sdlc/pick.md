# sdlc pick — choose what the factory runs next

Read only from `sdlc`'s **Dispatch**, when the user typed `/sdlc pick`. Finds open tickets worth cooking, and puts `factory-ready` on the ones the user chooses. It starts no runs.

`RUN=${CLAUDE_PLUGIN_ROOT}/skills/sdlc/factory/run.sh`

**Arguments:** optional `n` (tickets to scope, default 5, at most 10), optional ticket keys (scope exactly these; `KEY@/abs/path`, or the cwd repo), optional repo paths.

Who does what:

| Step | Who |
|---|---|
| list, sort, store, label | `run.sh`, no model |
| scope one ticket | `scope-<KEY>`, agent `sdlc-kit:scoper` (Opus, always) |
| cook it | Opus, or Sonnet when the scoper calls the ticket small and routine with a quick check on every step |

The scoper is where the money goes on purpose: its brief is what the cook works from.

## 1. List

Keys given → use those. Else `bash $RUN backlog [paths]` (no path → every watched repo, or the cwd repo when none is watched). Each line is `KEY<TAB>dir<TAB>scope`, best first; tickets that carry the label or already ran are left out. Pass on every `skip` line. For `linear <dir>: …`, list that team's open unstarted issues without the label with the Linear MCP.

A `scope` other than `-` is a verdict from the last 3 days: reuse it, don't scope again. Of the rest, take the first `n`. Say how many are left.

## 2. Scope

Spawn one background agent per ticket, all in one message:
`Agent(name: "scope-<KEY>", subagent_type: "sdlc-kit:scoper", description: "scope <KEY>", prompt: "ticket: <KEY>\nrepo: <dir>")`. For Linear, or a Jira ticket `acli` can't read, add the ticket text to the prompt.

Pipe each final message into `bash $RUN scope <KEY>@<dir>` (`<<'EOF'` … `EOF`). It stores the brief and prints the verdict. Pass the message on whole: a `good` without its brief is stored as `detail`.

## 3. Show

Three groups, leaving out empty ones, one line per ticket: `<KEY> — <title> (<size>, <model>): <why>`.

- **Good to run**: with the path of its brief (`${SDLC_FACTORY_HOME:-~/.claude/sdlc-factory}/scope/<KEY>.md`)
- **Stale**: suggest closing it. Close nothing unless the user says so.
- **Needs detail**: its `questions`, each with the recommended answer. `/sdlc-kit:create-ticket update <KEY>` fills them in with the user.

## 4. Choose

No good ticket → stop here. Else ask (AskUserQuestion, multiSelect: "Which tickets may the factory run?"; one option per good ticket, at most 4 per question and 4 questions). The label is the user's approval, so only a ticket the user picked here gets it: a skipped question or no answer means none.

`bash $RUN label <KEY>@<dir> …` with exactly those. A line that says to use the tracker's MCP → add `factory-ready` to that ticket's labels there, keeping the others.

End with what was labelled and whether it will run: `bash $RUN status` first line. On → the next check, within 15 minutes, takes them. Off, or the ticket's repo isn't listed as watched → `/sdlc on` in that repo starts them.
