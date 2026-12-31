---
name: prove-it
description: "Prove a change works the way it is used: a fresh prover agent finds how the repo verifies changes and drives it black-box (Playwright with video for UI, dry runs for workflows, local server or authorized QA deploy for APIs), ending in a PROVE-IT verdict with evidence. Run by implement step 9.6 and agent-team's prove station."
argument-hint: "[KEY | \"acceptance criteria\"] [--base <ref>] [--allow-qa-deploy] [--post]"
when_to_use:
  - /prove-it
  - prove it works
  - prove this change
  - test it like a user
  - black-box test this
---

# prove-it

On Codex, follow the [Codex runtime notes](../codex.md); on Antigravity, follow the [Antigravity runtime notes](../antigravity.md) for tool calls and skill paths. Codex without subagents: run `agents/prover.md`'s procedure inline in this chat, with the same inputs and output.

A thin launcher. The procedure lives in the `prover` agent; this skill gathers its inputs, spawns it, and relays the verdict. Runs in one checkout, `DIR` (the caller's worktree, else the cwd's repo).

## Arguments

`$ARGUMENTS`:
- A ticket key (`[A-Z]+-\d+` or `GH-<n>`), or acceptance criteria in plain words. Neither → the ticket key in the branch name; none → build ACs from the branch's commit messages (`git -C <DIR> log origin/<base>..HEAD --format=%B`) and say so.
- `--base <ref>`: the base. Default `git -C <DIR> symbolic-ref refs/remotes/origin/HEAD` (short name). Run `git -C <DIR> fetch origin <base>` first; the prover always gets `origin/<base>`, never a possibly stale local branch.
- `--allow-qa-deploy`, or the user saying in plain words that deploying to QA is fine: the prompter's deploy authorization. Production is never authorized.
- `--post`, or the user asking to post the findings on the PR: run step 8.

## Steps

1. **ACs.** A key → `sdlc-kit:fetch-ticket` (reuse ACs already in this session). Keep the AC lines verbatim, with their `T#`s.
2. **Inputs.** Changed files: `git -C <DIR> diff --name-only origin/<base>...HEAD` plus uncommitted (`git -C <DIR> status --porcelain -- ':(top,exclude).sdlc'`). Empty → print `PROVE-IT: {"pass":null,"strategy":"none","reason":"no changes"}` and stop. Evidence dir, created with `mkdir -p`:
   - caller-given (agent-team: `<AGENT_TEAM_HOME>/<slug>/proof/`), else
   - a key → `${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/proofs/<KEY>/`, else
   - `${SDLC_KIT_HOME:-$HOME/.claude/sdlc-kit}/proofs/<branch with / as ->/`.

   Then add a fresh run folder, `<that dir>/<UTC time as YYYYMMDD-HHMMSS>/`, so a stale `strategy.md` from an earlier run is never read as this one's.
3. **Model.** `sonnet`; `opus` when the change touches auth, payments, data migrations or deletes data.
4. **Spawn.** `Agent(name: "prover-<KEY or slug>", subagent_type: "sdlc-kit:prover", description: "prover <KEY or slug>", model: <model>, prompt: …)` with ACs inline, changed files, base, `DIR`, evidence dir, `Deploy` (`none` or `qa authorized: <the prompter's words>`) and `Mode` (`attended`, or `unattended` per **Unattended**). Never the plan, the brief, or your reasoning.
5. **Deploy approval.** The prover ends with `NEEDS-APPROVAL: <command and target>` → ask (AskUserQuestion: "Prover wants to run `<command>` against `<target>`. Allow?" allow / local only / stop). It ends with `NEEDS-PUSH: <branch>` → ask (AskUserQuestion: "The QA deploy needs `<branch>` pushed. Push it?" push / no). Ask only when `git -C <DIR> status --porcelain -- ':(top,exclude).sdlc'` is empty: the push must carry the change, and a caller such as `implement` (step 9.6) commits after the proof. Dirty, or `git -C <DIR> log -1 --format=%B` has the line `Checkpoint: pass 1` (`implement` replaces that commit after the proof, so it must never be pushed) → answer "refused" without asking and say the QA proof waits for the commit. On push, you run `git -C <DIR> push -u origin <branch>`; the prover never pushes. Resume it with `SendMessage(to: "prover-<…>")` and the answer.
6. **Verdict.** Parse the `PROVE-IT:` line. Show: strategy and its source, per-AC result, findings with repro, evidence dir. `pass: null` → state the reason; it is not a failure. `unproven` not empty → a **partial proof**, never a pass: name each unproven AC first, and turn a `pass: true` beside it into `null`.
7. **Keep the spec.** Only when `e2e_suite` is set and `pass` is true. No question: decide whether the spec is essential, a test worth running on every change. Essential = all of:
   - **Deterministic and self-contained:** runs on the suite's own harness, with no QA or deployed target, real third-party service, or fixed sleep.
   - **Not already covered:** no test in the branch diff or in `<e2e_suite>` checks the same AC behavior at the same seam (grep the suite for the route, component or flow).
   - **Costly to break:** a user-facing flow, a cross-boundary contract (API, migration, auth, payments), or the repro of a finding fixed in this run.

   Essential → copy it into `<e2e_suite>`, adapt it to the suite's conventions, and run it there. Green → keep it. Still red after one adaptation pass → delete the copy. Report `Spec kept: <path>`, or `Spec not kept: <the failed criterion or the red run>`. Never commit; the caller does.

8. **Post to the PR.** Only with `--post`. Post the evidence itself, not paths to it, and push nothing until the user says post:
   1. Write the comment: the verdict table (one row per AC, result and proof), findings with repro, then the evidence, each file written as `{{EVIDENCE}}<path>?raw=true` with `<path>` relative to the run folder. Visual states go in tables of `| state | base | branch | diff |` with `<img width="280">` cells, captioned from `shots/captions.json`, changed states first. Other screenshots and GIFs go inline in rows of up to four. Videos are links, since GitHub only inlines uploaded ones. End with a line saying `proof-assets/<KEY or slug>` holds evidence only and can be deleted once the PR closes.
   2. Show the draft with the files it will upload and ask (AskUserQuestion: "Push this evidence and post it on `<n>`?" post / don't post). Don't post → stop; nothing left the machine.
   3. `bash ${CLAUDE_PLUGIN_ROOT}/skills/prove-it/pr-evidence.sh <DIR> <KEY or slug> <run folder>` pushes the run's images and videos to branch `proof-assets/<KEY or slug>` and prints the URL prefix `https://github.com/<owner/repo>/blob/<sha>/proof/<KEY or slug>/<run>/`. Replace every `{{EVIDENCE}}` with it; `<owner/repo>` is the part after `github.com/`. No output → the run has no images or videos: drop the evidence lines.
   4. `gh pr comment <n> --repo <owner/repo> --body-file <draft>`.

Report only. prove-it never fixes the change; the caller decides (`implement` gets one fix round).

Last line, for callers: the prover's `PROVE-IT:` JSON line, with `"evidence_dir":"<path>"` added and otherwise unchanged, but for step 6's `null`.

## Unattended

Unattended = inside an [unattended run](../sdlc/autonomous.md#unattended-runs) past its gate, or agent-team away mode. Inside one:
- Step 4: `Mode: unattended`. `Deploy` is `qa authorized` only when the run's original prompt or the approved ticket said so; the prover may also find the repo's own permission.
- Step 5: `NEEDS-APPROVAL` is never reached (an unattended prover does not ask). `NEEDS-PUSH` → answer "refused": pushing belongs to `deliver`, so the prover falls back to `needs QA deploy`.
- Step 7: runs as written (it asks nothing).
- Step 8: skip; `deliver` puts the evidence in the PR body.
