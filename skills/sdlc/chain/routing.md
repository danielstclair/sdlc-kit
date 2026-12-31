# chain routing table

One row per skill in `skills/`. `test.sh` fails when a skill has no row.

- **fork**: runs in a background `Agent` on the row's model and effort. Only for leaf skills: they spawn no subagents and ask the user nothing, or answer their own questions through a `## Unattended` section. A subagent can neither spawn nor ask.
- **inline**: runs in this session with the Skill tool, on the session model. These skills spawn their own subagents and pick their models themselves, or, like `commit-messages`, are a format other skills load, so a fork would save nothing.
- **handoff**: the whole task goes to that skill before chain's gate, because the skill has its own gate.
- **never**: chain does not call it. The user types it, because the skill is typed only.

| skill | mode | model | effort | inputs | outputs |
|---|---|---|---|---|---|
| fetch-ticket | fork | haiku | low | KEY | ticket summary, ACs, links |
| daily-triage | fork | sonnet | low | none | `DAILY-TRIAGE:` picks |
| taste-test | fork | sonnet | high | mode, feature or scope | `.audits/report.html`, findings |
| pre-review | fork | sonnet | medium | owner/repo#N | `PRE-REVIEW:` brief |
| commit-messages | inline | session | session | staged diff | commit message |
| implement | inline | session | session | KEY, `--worktree`; or a bug list for review mode | branch, worktree, local commit |
| deliver | inline | session | session | worktree, base | PR URL, CI result |
| check-pr | inline | session | session | PR URL | CI result, review items |
| pr-feedback | inline | session | session | PR URL or KEY | applied, skipped items |
| review | inline | session | session | level, PR, branch or path | findings |
| prove-it | inline | session | session | KEY or ACs, `--base`, `--allow-qa-deploy` | `PROVE-IT:` verdict, evidence dir |
| design-loop | inline | session | session | artifact, file or URL, reaction, `--min`, `--rounds` | `DESIGN-LOOP:` grades, improved design |
| sdlc | handoff | session | session | KEY, description, or several KEYs | `SDLC-HANDOFF:` |
| agent-team | handoff | session | session | task, `--away` | brief, diff or findings |
| create-ticket | handoff | session | session | description or KEY | KEY |
| release | never | — | — | PRs | type `/release <PRs>`, or `/release --until-clean <PRs>` |
| guards | never | — | — | on, off, reset | only the user switches guards |

## Escalation

A forked step runs on opus when the change touches auth, payments, data migrations or deletes data. This is the rule agent-team uses for its verifier. Inline steps can't change model, so the gate warns when a trigger applies and the session is not on opus.

A forked step that fails or returns no usable output gets one retry one tier up (haiku → sonnet → opus). If that fails too, stop.
