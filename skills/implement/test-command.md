# Test command discovery

Determine how to run tests (and lint/typecheck/build, which `deliver` reuses) for this repo, first match wins:
1. Repo agent docs: `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING*`.
2. CI workflow steps (`.github/workflows/*`, `.gitlab-ci.yml`, `.circleci/`, `Jenkinsfile`): copy the commands CI runs.
3. Manifests:
   - `package.json` scripts, run with the lockfile's manager: `package-lock.json` → npm, `pnpm-lock.yaml` → pnpm, `yarn.lock` → yarn, `bun.lockb`/`bun.lock` → bun
   - `Makefile` / `justfile` / `Taskfile.yml` → their `test` / `lint` / `check` targets
   - `pyproject.toml` / `tox.ini` / `noxfile.py` → `pytest` via `uv run`, `poetry run`, `tox` or `nox` (whichever the repo uses)
   - `Cargo.toml` → `cargo test`; `go.mod` → `go test ./...`
   - `build.gradle(.kts)` → `./gradlew test`; `pom.xml` → `./mvnw test` (or `mvn test`)
   - `*.sln` / `*.csproj` → `dotnet test`; `Gemfile` → `bundle exec rspec` / `rake test`; `mix.exs` → `mix test`; `Package.swift` → `swift test`; `composer.json` → its `test` script or `vendor/bin/phpunit`
   - `*.xcodeproj` / `*.xcworkspace` → `xcodebuild test` or the repo's `fastlane` lane
