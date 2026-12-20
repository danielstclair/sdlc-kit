### Changed

- `implement`: one human gate, the plan. Commits without asking; base branch and test command are asked only when they can't be detected. Step 10 reports and points at `/deliver`.
- `deliver`: runs the resolved checks without confirming them. Chained from `implement`, it opens the PR as a draft instead of gating on the preview; unattended runs still open it ready.
- `pr-feedback`: bot-only feedback applies the default verdicts without the gate.
- `prove-it`: keeps an essential proof spec in the e2e suite without asking.
- `check-pr` hook: a one-line hint after `gh pr create` instead of a question.
