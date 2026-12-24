---
name: daily-triage
description: "Pick what to work on now: at most 3 picks from review requests, my PRs, assigned issues, sdlc-factory runs, Sous tasks and planning files. Read-only, unattended, ends in a `DAILY-TRIAGE:` JSON line for Sous."
when_to_use:
  - /daily-triage
  - what should I work on
  - daily triage
  - pick my next task
model: sonnet
effort: low
allowed-tools: Bash(bash ${CLAUDE_PLUGIN_ROOT}/skills/daily-triage/gather.sh), Bash(sous show:*), Bash(sous gh pr:*), Read, Grep
---

# daily-triage — what to cook next

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths.

Answers "what should I work on now?" with at most 3 **picks**. The Sous app runs it headless (`claude -p "/daily-triage"` in the planning dir) and parses the last line of the reply, so every run is:

- **Unattended**: nobody answers questions mid-run. Make every judgment call yourself and finish with picks; when data is thin, pick from what you have and say so in `why`.
- **Read-only**: the reply is the only output. Files, Sous, Jira and GitHub stay exactly as you found them.
- **Fast**: about 30 s. One gather call, then at most 2 follow-up reads (`sous show <KEY>`, `sous gh pr <owner/repo#N>`, Read), only to confirm a pick's next action.

## 1. Gather

```bash
bash ${CLAUDE_PLUGIN_ROOT}/skills/daily-triage/gather.sh
```

One call, about 2 s. It prints one `=== <source>` section per source. A source that is missing or failed prints `SKIP <source>: <reason>`: put each such `<source>` in `skipped_sources` and work from the rest. Done when you hold the output; a skipped source stays skipped.

What the sections don't say:

- `today` carries `generated_at`; copy it verbatim.
- Sous tasks: each project's `lanes in board order` line pairs every lane with its status word. Read lane names for meaning (`Now` is in flight, `Up Next` is queued, `Paused` is parked); when names say nothing, later `doing` lanes are further along. Initiatives are containers, never picks.
- PR rows carry no created date; `updated` is the age signal, and the least recently updated row has waited longest.
- GitHub issues: open issues assigned to me, 20 most recently updated, keyed `GH-<n>`. An issue whose `GH-<n>`, `#<n>` or number shows up in one of my PR rows' branch or tasks (same repo) is already in work: treat it as that PR, not a separate pick.
- sdlc-factory: the `factory:` line is its switch: `on` takes tickets labelled `factory-ready` by itself, `draining` and `off` take none. Each `watching <org/repo> | <tracker> | <Sous project>` line is a repo it takes them from. `parked` = queued while the factory is off, so nobody works on it.
- sdlc-factory: `run` is `live` until the run ends, then `ended <date>`, its age; `pr state` tells whether its PR is still open.
- agent-team: a brief modified today marks its task as in flight.
- Plan: `✅` done, `🔄` in work, `⚠️` slipped. The heading's `· <dates>` is the item's scheduled window.

### Planning dir (optional)

`$DAILY_TRIAGE_PLANNING_DIR`, else the current dir when it has `now/todo.md` or `plans/`. Without one, the planning sources print `SKIP planning` and the picks come from Sous and sdlc-kit alone. The convention, every file optional:

| Path | Read as |
|---|---|
| `now/todo.md` | open `- [ ]` items in the first `## ` section (this week) |
| `now/follow-ups.md` | table rows whose last column isn't Done/Closed |
| `plans/<YYYY-QN>-plan.md` | `### ` items from `## Committed` to `## Deferred`, each with its status line |
| `weekly/*.md` | newest file's `## Blockers` and `## Next Week` |
| `CLAUDE.md` | a fiscal calendar table (`` | `2027-Q1` | … | Nov 2, 2026 | Feb 21, 2027 | … ``) picks the plan for today; without one, the newest plan |

## 2. Drop

Remove before ranking:

- **In flight**: work already owned by a live session, a `live` factory run, or a fresh agent-team brief. While the factory is `on`, so is every ticket labelled `factory-ready` that a `watching` line covers: a GitHub issue in that `<org/repo>`, a task of that Sous project, a Jira task when a watched repo's tracker is `jira` (about to pick one, check `sous show <KEY>`: a `Repo:` line naming no watched repo means the factory won't take it). The same label anywhere else changes nothing. A live session owns an item when its key, branch or `repo#N` appears in the session's name or cwd. Keep the item only if it is also waiting on me (tier 1).
- **Finished**: factory runs whose PR is merged or closed, whatever their stage; `done` and `cancelled` runs; plan items marked `✅`.
- **Not mine to act on**: drafts; review requests already `review=approved`; bot PRs (dependabot, renovate) with `ci=failure`.

## 3. Rank

Walk the tiers in order and stop at 3 picks. Inside a tier, longest-waiting or most overdue first. One item found in several sources (a Jira key in Sous, todo and the plan) is one pick.

Tier 1 fills at most 2 picks, so the third goes to the best tier 2 or 3 item. Only when tiers 2 and 3 are both empty does the third pick come from tier 1.

1. **Waiting on me**: anything blocking someone else or stopped until I act.
   - Review requests on others' PRs, least recently updated first.
   - Factory runs at `needs-you`, `failed`, `ready` with an open PR, or `at-the-pass` with the run `ended`.
   - My PRs with `ci=failure` or `review=changes_requested`.
2. **Committed and due**: plan Committed items not `✅` whose window has started or passed; any task or follow-up due within 3 days of today, or overdue; GitHub issues labeled like a priority or bug (`priority*`, `p0`/`p1`, `bug`, `urgent`), most recently updated first.
3. **Quick wins**: one obvious next step, e.g. a `parked` factory run (`why`: the factory is off), merge my green approved PR, send a one-message follow-up, finish an in-flight-lane task whose PR is already up, or a small assigned GitHub issue updated in the last 7 days.

## 4. Report

Classify each pick:

| Pick | kind | action | source |
|---|---|---|---|
| Review request, human author | pr | pre-review | github |
| Review request, bot bump | pr | review | github |
| My PR | pr | open | github |
| Factory run with an open PR | run | open | sdlc-factory |
| Factory run stopped before a PR | run | run-sdlc | sdlc-factory |
| Jira task, code work, no PR yet | task | run-sdlc | jira |
| Jira task in progress, or non-code | task | do | jira |
| GitHub issue assigned to me | task | run-sdlc | github |
| Plan item | task | run-sdlc or do, as for a Jira task | plan |
| Task in a local (non-Jira) Sous project | task | run-sdlc or do, as for a Jira task | sous |
| Follow-up row | followup | do | follow-ups |
| Todo line with no key | note | do | todo |

`ref` is the ticket key (Jira or Linear, `PROJ-123`), the PR (`owner/repo#N`), the GitHub issue's `url` (unambiguous across repos, and `/sdlc` takes it as `GH-<n>`), or for a follow-up or note its text cut to about 60 characters. `why` is at most 15 words naming the signal: who is blocked, how long, which date. Example: `Travis waiting since Dec 1; SEO fix blocks PROJ-7266.`

Reply in exactly this shape. The `DAILY-TRIAGE:` line is the last line, bare, outside any code fence, with nothing after it:

```
Daily triage — <weekday> <YYYY-MM-DD>

Factory: <on | draining, with its reason | off, N parked>

1. <ref> — <title>
   <why>
2. …

Skipped: <skipped_sources, or none>
DAILY-TRIAGE: {"generated_at":"<ISO8601>","picks":[{"ref":"…","title":"…","kind":"task|pr|run|followup|note","why":"…","action":"run-sdlc|pre-review|review|open|do","source":"jira|sous|github|sdlc-factory|todo|follow-ups|plan"}],"skipped_sources":["…"]}
```

Leave the `Factory:` line out when the factory is off with nothing parked. On with no `live` run → end it with `, idle: /sdlc pick finds it work`. It never goes into the JSON.

The JSON is one line of valid JSON: picks in rank order, `\"` and `\\` escaped inside strings, no line breaks. With no candidates, `"picks":[]` and the list says so. If the gather call fails outright, still end with the line, `"picks":[]` and `"skipped_sources":["gather"]`.
