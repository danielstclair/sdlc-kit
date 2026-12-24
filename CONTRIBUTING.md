# Contributing

sdlc-kit enforces its rules in code and tests. A change is ready when every check below passes.

## Run the checks

Every suite, from the repo root:

```sh
for t in $(find skills evals/outcome -name test.sh -o -name '*.test.sh' | sort); do bash "$t" || echo "FAILED $t"; done
```

`skills/sdlc/test.sh` also checks that every relative markdown link and anchor in the README, docs, CONTRIBUTING, CHANGELOG, skills and agents resolves, and that all three plugin manifests carry the same version.

Lint every shell script:

```sh
shellcheck -S warning $(git ls-files '*.sh')
```

Validate the plugin:

```sh
claude plugin validate .
agy plugin validate .
```

Skill routing and behavior, whenever you change a skill's name, description, triggers or dispatch (cases live in `evals/`):

```sh
claude plugin eval . --ablation none --runs 3 --allow-tools Bash --tag routing --tag behavior
```

How the factory reads messages, whenever you change `skills/sdlc/factory/intents.md` (sentences and expected intents live in `evals/intents/cases.jsonl`; paid, under a minute; a wrong release is never acceptable):

```sh
bash evals/intents/run.sh
```

CI runs the suites on macOS and Ubuntu, plus shellcheck, the manifest version match and the skill-name check (`.github/workflows/test.yml`). Evals are not in CI: run them yourself and put the result in the PR when you touch routing.

## GitHub Pages

The site is served directly from `docs/`. Edit `docs/index.html` for the landing page, `docs/guide/index.html` for getting started, or the relevant topic page under `docs/guide/`. When adding or removing a skill, update its `data-skill` interface table. For a local preview, run `python3 -m http.server 8000 --directory docs` and open `http://localhost:8000/guide/`. Use relative links within the site so they work under the `/sdlc-kit/` prefix. Run `python3 scripts/check-pages.py` to check published paths, anchors and skill-table coverage. Changes under `docs/` deploy on pushes to `main`; the Pages workflow can also be run manually.

## Version

A PR never bumps the version and never edits `CHANGELOG.md`. Add each user-visible change to a fragment, `changes/<branch>.md`, under `### Added`, `### Changed`, `### Fixed` or `### Removed`; fragments never conflict, so PRs can merge in any order. `release` cuts the version once per release with `skills/release/bump.sh` (configured in `.claude/release.json`): it groups the fragments into a dated section and deletes them; minor when any has Added or Removed, else patch. All three manifests must carry the same version; `skills/sdlc/test.sh` fails when they differ.

## Rules for scripts and skills

- Write code that explains itself: clear names, small functions. Do not add explanatory comments to new code; a short usage header at the top of a script is fine.
- Keep shell logic in scripts, not in skill prose. A skill step is one plain command per Bash call, naming its directory (`git -C`, `--prefix`) because a subagent's cwd resets.
- Every skill that asks the user something at a gate has a `## Unattended` section with the fixed answer to each gate (`implement`'s lives in `skills/implement/modes/unattended.md`). A new gated skill without one cannot run inside `/sdlc`, `/sdlc chain` or factory mode.
- Typed-only skills (factory and chain mode) must not fire on their own; give them a must-not-fire eval. `release` fires only on an explicit ask to merge or release; it has both a must-fire and a must-not-fire eval.
- A new skill gets at least one routing eval in `evals/<case>/`, and a `test.sh` when it has scripts.
- New behavior gets a test that fails without it. Write the test first.

## Pull requests

Keep a change to one concern, with its test and its changelog line. Do not push, merge or release on someone else's behalf; the merge gate in this kit exists to stop that.
