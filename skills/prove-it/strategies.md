# prove-it strategies

The fallback when the repo has no verification skill and no convention covers the change. The repo's own way always wins. Add rows as new kinds of change come up.

| Change | Proof | Evidence |
|---|---|---|
| Frontend (components, pages, styles) | Start the dev server on a free port; `@playwright/test` spec driving the changed flow as a user, `video: 'on'` | spec, video, screenshots, trace on failure |
| Server-rendered output (SSR/SSG markup, meta tags, crawler-visible content) | Start the server; fetch the raw HTML with `curl` or Playwright's `request.get` (no JS) and assert on it. Server-side states come from the repo's mock server, fixtures or test backend; `page.route` can't reach the server's own calls | raw HTML, assertions, plus a browser run for the hydrated view |
| GitHub Actions workflow | `actionlint`; `act -n` (dry run) for the triggering event, or `act -j <job>` when the job runs locally without secrets | lint output, job graph, act log |
| Other CI config (CircleCI, GitLab, Buildkite) | The provider's local validator (`circleci config validate`, `gitlab-ci-local --list`) | validator output |
| CLI or script | Build it, run the changed commands with realistic args, including a bad input | commands, stdout/stderr, exit codes |
| HTTP or gRPC API | The repo's convention first (local stack, docker-compose, or an authorized QA deploy); else start the server locally and call the changed endpoints with `curl` / `grpcurl`, including an error case | requests, responses, status codes, server log |
| Background job, queue consumer | Run it locally against the repo's local deps; enqueue a real message; observe the side effect | input, output, logs |
| Database migration | Apply to a throwaway DB (container), then roll back if the repo supports it | migration log, schema diff |
| Terraform / OpenTofu | `init -backend=false` + `validate`; `plan` only when local credentials target a non-prod workspace | validate output, plan |
| Helm / Kubernetes | `helm template` + `helm lint`; `helm diff` against a non-prod release when available; `kubeconform` on the output | rendered manifests, diff |
| Dockerfile | `docker build`, then run the image and hit its entry point | build log, run output |
| Claude skill, agent or prompt | Headless run in a scratch dir: `claude -p "<a request that should trigger it>" --output-format stream-json`; check it loads and follows the changed steps | transcript |
| Library or package | A throwaway consumer script outside the package importing the public API the way a caller would | script, output |
| Config or feature flag | Run the app with the flag on and off; observe both behaviors | both runs |
| Docs only, pure refactor, types only | No observable behavior: `pass: null`, `strategy: "none"` | reason |
