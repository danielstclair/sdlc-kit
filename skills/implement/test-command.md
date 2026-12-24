# Test command discovery

Run `bash ${CLAUDE_PLUGIN_ROOT}/skills/implement/detect-commands.sh <DIR>`. It prints one JSON line: `test`, `lint`, `typecheck` and `build`, each `{cmd, source}` or `null`, and, unless all four came from config, `hints` (the command-looking lines of the repo's agent docs and CI files, as `file:line: text`). Do not read the docs, workflows or manifests yourself; the script already has.

For each key, first match wins:
1. `source: "config"` (`commands.<key>` in the sdlc config, see [docs/reference.md](../../docs/reference.md#sdlc-config)) → use it as is.
2. A `hints.docs` line that names the command for that key → use it. The repo's own docs beat anything inferred.
3. A `hints.ci` line that runs it → copy what CI runs (drop CI-only flags such as `--locked`, `--ci`, coverage uploads).
4. The script's manifest value.
5. Still `null`: `xcodebuild test` or the repo's `fastlane` lane for an Xcode project; otherwise none.

When a hint changed the answer, say which line in the resolved-commands line (`test: pnpm test (AGENTS.md:12)`), so the user can pin it under `commands` in `.sdlc/config.json` and skip discovery next time.
