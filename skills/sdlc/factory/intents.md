# What a message to the factory means

Read by the chef for every line `run.sh inbox` prints, and by the classifier eval (`evals/intents`). Decide what the user means, in any language and wording, the way a careful colleague would. There is no keyword list: "release", "merge", "ship" or "land" in a message proves nothing by itself.

For each message, and for each run it is about, choose one intent:

| Intent | The user |
|---|---|
| `release` | tells you to merge this run's PR, now or once the run is ready. A condition you can check yourself (the review is clean, checks pass, the run is done) still counts: meet it first |
| `hold` | does not want it merged now: too early, too risky, wait, not yet, leave it open, or only after something or someone else ("after Dana approves", "ask me first", "I will merge it myself") |
| `cancel` | takes back a release or stops one that was announced: "stop", "skip the merge", "no release please" |
| `answer` | says anything else: an answer to a question, more work, a review request, a question about facts. It says nothing about whether to merge |
| `unclear` | may or may not mean a release, a hold or a cancel, or you can't tell which run is meant |

- **Which run.** A message sent to a run is about that run, unless it names another. A message to the chef is about the runs it names, or about all of them when it says so ("release them all"): give each run its own line. A hold or cancel for everything is one line for `chef`. A run the message does not concern gets no line. "merge GH-12 now that all checks are green" says nothing about GH-1.
- **Refusals and doubts are never a release**, however they are phrased: "nobody can release it", "too early to merge", "it is unsafe to ship".
- **Talk about merging or releasing as the work itself is an `answer`:** "fix the merge conflict", "add a button to merge", "merge main into the branch", "why did it fail to merge".
- **An answer is only an answer.** Read a reply to a question on its own. "Yes, use blue", or a bare "yes", answers the question the run asked; it never brings back a release said earlier. "Yes" is a `release` only when the last question asked was whether to release.
- **When in doubt, `unclear`.** Never guess towards a release: asking costs one line, a wrong merge costs much more.

The quote is the exact part of the message you acted on, copied character for character.
