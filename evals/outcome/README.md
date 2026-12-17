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

Each case directory holds `prompt.md` (the request and run limits), `case.yaml` (`context.scaffold_script: scaffold.sh`, the only place the eval docs allow it), `scaffold.sh`, `accept.sh` and `graders/`. `scaffold.sh` takes no arguments, starts in the empty workspace and builds the repo, writes the ticket to `.sdlc/tickets/LOCAL-1.md` (shape of `skills/create-ticket/template.md`, `status: todo`), sets `{"tracker": "file"}` in `.claude/sdlc.json`, and commits. The prompt is the same plain request in both arms and never mentions the acceptance test. The one grader per case only checks that the agent ran a command; the score that matters is `accept.sh`.

`accept.sh` lives next to the case, never in the workspace, so the agent cannot see it. It is called as `accept.sh <workspace-dir>` with that directory as cwd, writes its test files to a temp dir, and exits 0 when the work is right. It exercises behavior only, so it does not depend on the tests the agent writes.

## How scoring finds the work

`score` reads each run's kept sandbox: `<run>/out/trace.jsonl` (the transcript) and `<run>/sealed/home/cwd` (the workspace, mode 000 until `score` runs `chmod u+rx` on it). It never runs git or `accept.sh` inside the agent's directory. It exports the work into a scratch dir and runs `accept.sh` there with a scrubbed environment:

1. HEAD is not the root commit: HEAD's committed tree.
2. HEAD is still the root commit and a branch has commits beyond it (`sdlc` works on a branch): the newest such branch.
3. Otherwise, if the files differ from the root commit (ignoring `.sdlc`, `.claude` and `.git`): a copy of the working tree.
4. Otherwise the untouched root commit, which fails.

The tree is written file by file with `git ls-tree` and `git cat-file blob`, which read raw objects and apply no `.gitattributes` filters, so a smudge or process filter planted in `.git/config` does not fire. Git runs with `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `core.fsmonitor=false` and `core.hooksPath=/dev/null`, and a copied working tree never includes `.git`. `accept.sh` runs with stdin from `/dev/null` and is killed after `OUTCOME_ACCEPT_TIMEOUT` seconds (default 300, uses `perl`); a timeout counts as a failed run. Only the host-side `accept.sh` is ever run; a `.outcome/accept.sh` inside a workspace is ignored unless `OUTCOME_ALLOW_WORKSPACE_ACCEPT=1`, which only the unit tests set.

## Limits

- `accept.sh` still executes code the agent wrote (the exported project, for example `node` loading `lib/cart.js`). `score` is not a sandbox. Run it only on a machine or container you trust to run that code, and treat `run` the same way.
- `score` reads either `{cases: [{case, arm, run, workspace, transcript}]}` or the aggregate shape `claude plugin eval` writes (`cases[].arms.with[]` and `.without[]`, `tracePath` per run). The workspace is inferred from `tracePath` as above. A run whose workspace cannot be found counts as a fail; it still shows its tokens, so a row of 0 passes with nonzero tokens means the layout assumption broke. `run` saves the CLI output to `results/<stamp>/eval.log`.
- The Bash sandbox confines writes to the run's workspace, so a worktree created outside it may be refused. The agent then works in place, which scoring also handles.
- `run` passes `--trust-plugin` when `OUTCOME_TRUST_PLUGIN=1`. A fresh clone needs it (or an earlier interactive trust prompt) for `--json` and non-TTY runs, because the first run in an untrusted plugin directory asks for confirmation. `run` grants the agents `Bash Write Edit Read Glob Grep Skill Agent AskUserQuestion` with `--allow-tools`. In a headless run an `AskUserQuestion` call probably goes unanswered, so interventions counts attempts.
- Cases are small on purpose, so pass rates saturate on strong models. Token cost and interventions are the more telling columns until the suite grows to 10 cases.
