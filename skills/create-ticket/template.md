## Context
Why this work exists: the problem, what triggered it, who is affected.

## Goal
1–2 sentences: the outcome when done.

## Acceptance criteria
AC1 — <one observable behavior>
- Given <state>
- When <action>
- Then <result>
- Verified by: unit | integration | manual — <what is checked>

AC2 — ...

## Testing
Test command: `<cmd>`

T1 [AC1 · unit] <happy path case> — `path/to/file.test.ts`
T2 [AC1 · unit] <edge or negative case> — `path/to/file.test.ts`
T3 [AC2 · manual] <steps> — why no automated level fits

Regression risk: <areas likely to break>   (optional)

## Scope
- In: ...
- Out: ...

## Pointers
- Repo: <org/repo>
- Files (optional): starting points to read, `path/to/file.ts`, ... — not a list of files to change
- Related: tickets, PRs, Slack threads, docs (as links)

## Interface               (optional, recommended)
The exported names and signatures the T#s call (functions, component props, endpoints),
in signature terms: names, inputs, outputs. `implement` plans from this and picks its test seams
from it; its test author tests against it.

## Approach notes          (optional)
Decisions made, constraints, approaches rejected and why.

## Open questions          (optional)
