# Outcome benchmark

The routing evals in `evals/` check that a skill fires. This suite checks whether the work comes out right: each case seeds a small repo with a ticket, lets the agent take it from ticket to a local commit, then runs an acceptance test the agent never saw. Every case runs twice, with the kit and without it, so the table shows what the kit adds over vanilla Claude Code.

| Case | Stack | Ticket |
|---|---|---|
| `slugify-text` | node | add `slugify` |
| `cart-coupon-total` | node | coupon total ignores quantity |
| `parse-duration` | python | add `parse_duration` |
| `low-stock-report` | python | boundary, ordering and `None` in `low_stock` |
| `rotate-dry-run` | shell | add `--dry-run` to `rotate.sh` |

## Running

```sh
bash evals/outcome/run.sh run            # paid: 5 cases x 2 arms x 3 runs
bash evals/outcome/run.sh run --runs 1   # cheaper, marked Preliminary
bash evals/outcome/run.sh run --max-cost-usd 40
bash evals/outcome/run.sh score <aggregate-result.json> [results.md]
bash evals/outcome/test.sh               # free: scoring and scaffold checks
```

`run` calls `claude plugin eval` with `--ablation with-without --scaffold --keep-temp --json`, then scores every kept workspace and writes `evals/outcome/RESULTS.md`. Extra arguments go to `claude plugin eval`. Raw results land in `evals/outcome/results/` (ignored by git).

Per case and arm the table reports:

- pass rate: runs whose hidden acceptance test exits 0, out of runs
- median tokens: input, cache read, cache write and output, summed over the main transcript and its subagents with `skills/stc-mode/run.sh usage`
- interventions: total `AskUserQuestion` calls across the runs

The table is marked Preliminary while any case has fewer than 3 runs.

## How a case is built

Each case directory holds `prompt.md` (the request and run limits), `case.yaml` (`context.scaffold_script: scaffold.sh`, the only place the eval docs allow it), `scaffold.sh` and `graders/`. `scaffold.sh` takes no arguments, starts in the empty workspace and builds the repo, writes the ticket to `.sdlc/tickets/LOCAL-1.md` (shape of `skills/create-ticket/template.md`, `status: todo`), sets `{"tracker": "file"}` in `.claude/sdlc.json`, and writes `.outcome/accept.sh`. The prompt is the same plain request in both arms and never mentions the acceptance test. The one grader per case only checks that the agent ran a command; the score that matters is `accept.sh`.

`accept.sh` judges the result wherever the work landed: the checkout if it changed, otherwise the newest branch with commits beyond the scaffold commit (`sdlc` works in a worktree). Its test files are written under `.outcome/` when it runs, and exercise behavior only, so they do not depend on the tests the agent writes.

## Limits

- `.outcome/` lives inside the workspace, which the scoring contract requires, so an agent that runs `ls -a` can find it. It is git-excluded (`.git/info/exclude`), absent from `git status`, and not mentioned in the prompt or ticket. A runner that kept the acceptance test outside the workspace would be stricter.
- `score` reads either `{cases: [{case, arm, run, workspace, transcript}]}` or the aggregate shape `claude plugin eval` writes (`cases[].arms.with[]` and `.without[]`, `tracePath` per run). The docs say `--keep-temp` prints each sandbox path but do not put it in the JSON, so `score` looks for `.outcome/accept.sh` under the directory that holds the run's `out/` folder, and counts a run it cannot find as a fail. `run` saves the CLI output to `results/<stamp>/eval.log` so the printed paths can be matched by hand. Check the first real run's table for rows that fail with 0 tokens.
- The Bash sandbox confines writes to the run's workspace, so a worktree created outside it may be refused. The agent then works in place, which `accept.sh` also handles.
- Cases are small on purpose, so pass rates saturate on strong models. Token cost and interventions are the more telling columns until the suite grows to 10 cases.
