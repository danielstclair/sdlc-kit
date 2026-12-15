# stc-mode routing table

One row per skill in `skills/`. `test.sh` fails when a skill has no row.

- **fork**: runs in a background `Agent` on the row's model and effort. Only for leaf skills: they spawn no subagents and ask the user nothing, or answer their own questions through a `## Unattended` section. A subagent can neither spawn nor ask.
- **inline**: runs in this session with the Skill tool, on the session model. These skills spawn their own subagents and pick their models themselves.
- **handoff**: stc-mode stops and the whole task goes to that skill.
- **never**: stc-mode does not call it. Print the command for the user to type.

| skill | mode | model | effort | inputs | outputs |
|---|---|---|---|---|---|
| fetch-ticket | fork | haiku | low | KEY | ticket summary, ACs, links |
| daily-triage | fork | sonnet | low | none | `DAILY-TRIAGE:` picks |
| pre-review | fork | sonnet | medium | owner/repo#N | `PRE-REVIEW:` brief |
| commit-messages | inline | session | session | staged diff | commit message |
| create-ticket | inline | session | session | description or KEY | KEY (its preview is the gate) |
| implement | inline | session | session | KEY, `--worktree` | branch, worktree, local commit |
| deliver | inline | session | session | worktree, base | PR URL, CI result |
| check-pr | inline | session | session | PR URL | CI result, review items |
| pr-feedback | inline | session | session | PR URL or KEY | applied, skipped items |
| review | inline | session | session | level, PR, branch or path | findings |
| sdlc | handoff | session | session | KEY, or several KEYs | `SDLC-HANDOFF:` |
| agent-team | handoff | session | session | task, `--away` | brief, diff or findings |
| release | never | — | — | PR | type `/release <PR>` |
| sdlc-factory | never | — | — | — | deprecated alias, use `sdlc` |

## Escalation

Any step goes up one tier (haiku → sonnet → opus) when the change touches auth, payments, data migrations or deletes data. The same rule decides when agent-team's verifier runs on opus. Inline steps can't change model; say so in the gate when one of these triggers applies and the session is not on opus.

A forked step that fails or returns no usable output gets one retry one tier up. If that fails too, stop.
