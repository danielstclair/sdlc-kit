# Test command discovery

**The repo's own verification rules win.** `CLAUDE.md`, `AGENTS.md`, `CONTRIBUTING*` and the docs they name for testing say which suites a change must pass, which run only for the changed feature, and which wait until the user asks. Follow them wherever this kit says "full suite", "test command" or "local checks": there, the full suite is what the repo asks for on a change, not every test it has. Never run a suite the repo says to hold off on, on its own or inside a wider script. Where the repo proves a feature with its own end-to-end test, write that test and run only it. A repo that says nothing gets its whole test command.

Run `bash ${CLAUDE_PLUGIN_ROOT}/skills/implement/detect-commands.sh <DIR>`. It prints one JSON line: `test`, `lint`, `typecheck` and `build`, each `{cmd, source}` or `null`, and, unless all four came from config, `hints` (the command-looking lines of the repo's agent docs and CI files, as `file:line: text`). Do not search the docs, workflows or manifests for commands yourself; the script already has. It reads no rules, though: check the command it gives against the repo's rules above.

For each key, first match wins. A command that runs a suite the repo says to hold off on never matches as it stands, whatever its source: use the script or commands that leave that suite out.
1. `source: "config"` (`commands.<key>` in the sdlc config, see [docs/reference.md](../../docs/reference.md#sdlc-config)) → use it as is.
2. A `hints.docs` line that names the command for that key → use it. The repo's own docs beat anything inferred.
3. A `hints.ci` line that runs it → copy what CI runs (drop CI-only flags such as `--locked`, `--ci`, coverage uploads).
4. The script's manifest value.
5. Still `null`: `xcodebuild test` or the repo's `fastlane` lane for an Xcode project; otherwise none.

When a hint changed the answer, say which line in the resolved-commands line (`test: pnpm test (AGENTS.md:12)`), so the user can pin it under `commands` in `.sdlc/config.json` and skip discovery next time. When the config or manifest value breaks the repo's rules, also give the user the exact `commands` line to pin, and leave the pinning to them: `local-checks.sh`, which checks a commit before a merge, runs the resolved command without reading any docs.
