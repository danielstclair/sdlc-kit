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
bash evals/outcome/run.sh sandbox-build  # once: builds the scoring container image
bash evals/outcome/test.sh               # free: scoring and scaffold checks
```

`run` calls `claude plugin eval` with `--ablation with-without --scaffold --keep-temp --json`, then scores every kept workspace and writes `evals/outcome/RESULTS.md`. Extra arguments go to `claude plugin eval`. Raw results land in `evals/outcome/results/` (ignored by git).

Per case and arm the table reports:

- pass rate: runs whose hidden acceptance test exits 0, out of runs
- median tokens: input, cache read, cache write and output, summed over the main transcript and its subagents with `skills/sdlc/chain/run.sh usage`
- interventions: total `AskUserQuestion` calls across the runs

The table is marked Preliminary while any case has fewer than 3 runs.

## How a case is built

Each case directory holds `prompt.md` (the request and run limits), `case.yaml` (`context.scaffold_script: scaffold.sh`, the only place the eval docs allow it), `scaffold.sh`, `accept.sh` and `graders/`. `scaffold.sh` takes an optional workspace directory (default: the current one, the empty workspace the eval starts it in) and builds the repo, writes the ticket to `.sdlc/tickets/LOCAL-1.md` (shape of `skills/create-ticket/template.md`, `status: todo`), sets `{"tracker": "file"}` in `.claude/sdlc.json`, and commits. The prompt is the same plain request in both arms and never mentions the acceptance test. The one grader per case only checks that the agent ran a command; the score that matters is `accept.sh`.

`accept.sh` lives next to the case, never in the workspace, so the agent cannot see it. It is called as `accept.sh <workspace-dir>` with that directory as cwd, writes its test files to a temp dir, and exits 0 when the work is right. It exercises behavior only, so it does not depend on the tests the agent writes.

## Safety

Scoring runs code the agent wrote: the project under test, plus whatever its git config and attributes make git execute. Nothing of that runs on your machine.

**`score` and `run` refuse to run without docker.** The host only parses the result JSON and the `trace.jsonl` transcript (read-only, and only if it is a regular file, not a symlink), finds the kept workspace at `<run>/sealed/home/cwd` (running `chmod u+rx` on those three directories), and starts a container. It never runs git, cp, diff or any other tool inside the workspace.

Each run is scored in a disposable container. Nothing is bind-mounted from the host: the workspace, the case's `accept.sh` and `sandbox/score.sh` are copied in with `docker cp`, so it works with any docker context, including a VM (colima) that cannot see the system temp dir.

```
docker create --name N --network none --read-only --tmpfs /tmp --tmpfs /work --cap-drop ALL \
  --security-opt no-new-privileges --pids-limit 256 --memory 1g --cpus 1 --user <uid>:<gid> \
  -v /ws -v /scripts sdlc-kit-outcome-sandbox:<hash> /scripts/score.sh
docker cp <workspace>/. N:/ws        # also accept.sh and score.sh into N:/scripts
docker start -a N
docker rm -f -v N                    # always, including after a timeout
```

The container has no network and writes only to its tmpfs and two anonymous volumes. `sandbox/score.sh` copies `/ws` to `/work`, picks the work as described below, and runs `accept.sh` there with a scrubbed environment, stdin from `/dev/null` and a `OUTCOME_ACCEPT_TIMEOUT` limit (default 300 seconds). `score.sh` exits 0 when `accept.sh` passes, 10 when it fails (or times out) and 20 on any internal failure (copy, checkout). The `docker start` has a wall-clock limit (`OUTCOME_DOCKER_TIMEOUT`, default the accept limit plus 120 seconds, uses `perl`). `score` reads the container's exit code: 0 is a pass; 10, 124, 137 and 143 are a failed run (rejected, timed out, killed); every other code, including 1, 20 and 125 to 127, is a sandbox error. `docker cp` follows a symlink given as its source, so `score` refuses a symlinked workspace before any docker call.

**Docker failures are not pass-rate drops.** If `create`, `cp` or `start` fails, or the container exits with a code that is not one of the above (a missing or non-executable `score.sh` exits 1 or 126, for example), `score` prints `sandbox error scoring ...` on stderr (docker's own error line, and a note that either docker failed or the workspace could not be copied or run: unreadable files, escaping symlinks, too large for the sandbox), writes a `Sandbox errors` warning above the table, adds `(n sandbox errors)` to that row's pass rate, and exits 3 after writing the table. `run` first runs a probe through the real flags and the real `score.sh`: a known-good tiny workspace must score 0 and a known-bad one 10, or it stops before spending anything. Signals: SIGINT, SIGTERM or SIGHUP while a container is scoring removes it and its volumes, then exits with 128 plus the signal (a SIGKILL cannot be caught, so remove `outcome-score-*` containers by hand). During the paid eval phase of `run` the same signals stop the eval process group at once and exit without scoring; the results already written under `results/<stamp>/` can be scored later with `run.sh score`.

- **Build the image once**: `bash evals/outcome/run.sh sandbox-build` (needs network; `sandbox/Dockerfile`, a small Node image with git, python3 and perl). The tag carries a checksum of the Dockerfile. Scoring needs no network.
- **`OUTCOME_UNSAFE_HOST_SCORE=1` scores on the host instead.** Dangerous: it runs git and `accept.sh` against agent-written content with only partial isolation. It exists for the unit tests and for CI on throwaway runners, and nothing else should set it.
- Only the host-side `evals/outcome/<case>/accept.sh` is ever run. A `.outcome/accept.sh` inside a workspace is ignored (`OUTCOME_ALLOW_WORKSPACE_ACCEPT=1`, host mode only, exists for the unit tests).

## How scoring finds the work

Inside the container, `score.sh` uses HEAD if it is past the root commit. If HEAD is still the root commit and a branch has commits beyond it (`sdlc` works on a branch), it checks out the newest such branch. Otherwise it keeps the working tree as the agent left it, which a fresh or untouched scaffold fails.

## Limits

- `score` reads either `{cases: [{case, arm, run, workspace, transcript}]}` or the aggregate shape `claude plugin eval` writes (`cases[].arms.with[]` and `.without[]`, `tracePath` per run). The workspace is inferred from `tracePath` as above. A run whose workspace cannot be found counts as a fail; it still shows its tokens, so a row of 0 passes with nonzero tokens means the layout assumption broke. `run` saves the CLI output to `results/<stamp>/eval.log`.
- The Bash sandbox of the eval harness confines the agent's writes to its workspace, so a worktree created outside it may be refused. The agent then works in place, which scoring also handles.
- `run` passes `--trust-plugin` when `OUTCOME_TRUST_PLUGIN=1`. A fresh clone needs it (or an earlier interactive trust prompt) for `--json` and non-TTY runs, because the first run in an untrusted plugin directory asks for confirmation. `run` grants the agents `Bash Write Edit Read Glob Grep Skill Agent AskUserQuestion` with `--allow-tools`. In a headless run an `AskUserQuestion` call probably goes unanswered, so interventions counts attempts.
- Tests: `test.sh` and `real-shape.test.sh` run scoring in host mode; `sandbox.test.sh` stubs docker and checks the exact flags and mounts; `docker.test.sh` (set `OUTCOME_DOCKER_TEST=1`, needs docker and builds the image) scores planted-config, smudge-filter, promisor and symlink-collision workspaces kept under `/tmp` in the real sandbox.
- Cases are small on purpose, so pass rates saturate on strong models. Token cost and interventions are the more telling columns until the suite grows to 10 cases.
