# Contributing to PulsHealth

Thanks for helping. This document covers the sign-off every commit needs, how
to get each component building, the rules that keep the app and the server in
step, and what to run before opening a pull request.

The iOS app is [on the App Store](https://apps.apple.com/us/app/pulshealth/id6757657354);
the self-hosted backend is pre-release (0.x). `docs/roadmap.md` lists what is
still outstanding. For anything bigger than a bug fix, open an issue first so
the design can be agreed before the code exists.

## Daily workflow (including AI contributors)

Use **task branch → pull request → `main`**. `main` is the authoritative,
buildable development branch; production is an explicitly selected revision.
There is no permanent `develop` branch and ordinary features do not pass
through a release branch. Components share a history, but may ship separately.

1. Define the expected behavior and acceptance checks. For a change larger
   than a bug fix, link an issue; keep it brief and use its checklist instead
   of creating another planning document.
2. Start one task branch from current `origin/main`, named for the component
   and task (for example, `app/saved-databases`). Keep the primary checkout on
   clean `main`; give each concurrent AI session its own branch and worktree.
   Never reset, rebase or remove a checkout another session is using.
3. Make small signed-off commits. A PR should solve one coherent problem;
   split larger work into independently safe increments. Client, receiver,
   schema and fixtures that must agree belong together in one PR.
4. Run the relevant local checks below and open a PR. For behavior changes,
   use a separate AI review of the actual diff and acceptance criteria; a
   trivial prose fix does not need a separate review session. Review findings
   are evidence to assess, not proof that tests or device checks passed.
5. Merge through GitHub after all applicable PR checks pass. Refresh the
   branch and re-run affected checks if `main` changes underneath it. Prefer
   squash merging task PRs, with a component-prefixed subject and DCO sign-off
   on the resulting commit. Merge overlapping PRs sequentially.
6. Verify the merged commit and post-merge CI. Delete the task branch/worktree
   only after preserving remaining local configuration and uncommitted work.
   Report the commit, checks and any remaining acceptance gates; say separately
   whether it was deployed, submitted to Apple, or actually released.

An AI can complete an authorized task through PR and merge without asking
for permission at each step. Shipping follows the maintainer's deployment or
submission instructions; a request to change code does not itself request a
production release. Do not bypass a failing check to finish a task.

### Check only what the change needs

Run fast, relevant checks while developing, then ensure the affected
component's full checks pass locally or in CI before merging. Slow database
or platform suites may run in CI; record where they ran instead of requiring
a duplicate local run. Check dependencies too: a catalog or protocol
change reaches several components. Do not re-run unchanged passing suites
without a new change or unresolved concern. Pure documentation fixes need
link/content review and the public-tree gate; run the site build when its
published content is affected. Integration and restore tests use scratch
stacks, never production data.

`ci.yml` conservatively scopes backend and site jobs on PRs using
`scripts/ci_scope.py`. Site/prose-only and iOS-app-only
PRs avoid unrelated backend builds, database tests and restore drills. Shared
contracts, scripts, workflow changes and unknown paths run the full suite.
The public-tree gate and check-selection tests always run. Pushes to `main`
and image-release calls run the full backend/site suite. The iOS workflow
reports on every PR and main push, selecting its tests inside the workflow.
Shared selector changes and generated catalog/knowledge inputs select iOS
checks. Home Assistant has independent CI and releases in
[PulsHealth/home-assistant](https://github.com/PulsHealth/home-assistant).
iOS CI creates its own simulator for each pinned SDK/runtime and downloads
the runtime only when missing, rather than depending on pre-created runner
devices. Both SDK matrix entries must pass when iOS tests are selected.

`main` requires PRs and these two GitHub Actions summary checks:
`CI result` and `iOS result`. Each summary verifies
its selection job and all selected tests; unrelated component tests skip
without leaving a missing required check. Branches must be up to date before
merging. Force pushes and branch deletion are blocked, and admins follow the
same rules. There is no required human approval, code-owner approval or merge
queue. Dependency advisories remain separate and non-blocking. Repository
settings are configured in GitHub; these workflow files supply the checks.

### Releases and urgent fixes

- **Site:** deploy an explicitly tested commit and verify the live pages.
- **Backend/viewer:** tag a tested commit contained in `main`. The existing
  `v*` tag namespace publishes all four backend images; it is not an iOS-only
  release tag. Pin the deployment to a version/digest, with the matching
  Compose files and migrations. Image publication does not deploy the stack.
- **iOS:** archive an exact clean commit, record the app version/build and
  source SHA, and validate that archive on TestFlight/device as appropriate.
  App Store submission and approval are separate from code merge.

Create a temporary `release/<version>` branch only when a frozen candidate
needs selected fixes while `main` moves on. New features still target `main`.
Normally fix on `main`, then cherry-pick the fix into the candidate through a
PR and validate it there. Do not pull all of newer `main` into a frozen
candidate. If an urgent or version-specific fix starts on the release branch,
carry its equivalent into `main` promptly. Keep a tag/release record before
retiring the branch; do not squash-merge a backport-only branch into `main`.

If `main` cannot safely ship an urgent fix, branch from the shipped revision
and reconcile the fix with `main`. The current backend publisher refuses
release tags whose commits are not contained in `main`; publishing a divergent
backend maintenance branch needs an explicit workflow change first. iOS
push workflows target `main`, so candidate fixes need PR checks or explicit
local release validation rather than assuming a branch push ran CI.

Deploy compatible server/schema support before clients that need it. Keep old
clients working and prefer additive migrations; a Git merge does not make
multi-component deployment atomic. Record the source revision and artifacts
actually shipped, and verify live behavior. Database rollback may need a
forward fix or restore rather than merely reverting a Git commit.

## Task status and release evidence

`python3 scripts/task-status.py --github` reports worktrees, recorded ownership,
dirty state, local ahead/behind counts and PRs without changing them. Run it
from your task checkout. `--claim <session-or-task>` explicitly records ownership
in private Git metadata and refuses to overwrite another owner. Unknown ownership
requires investigation; it never authorizes deletion. Remote counts are a local
snapshot until you fetch.

Use one candidate record rather than reconstructing evidence in each chat:

```bash
python3 scripts/release-record.py create /path/outside/repo/candidate.json --component ios --version <version> --build <unused-build>
python3 scripts/release-record.py record /path/outside/repo/candidate.json --name package-tests --status passed --method automated --reference <CI-run-URL>
python3 scripts/release-record.py verify /path/outside/repo/candidate.json
```

Creation requires a clean commit. The record binds evidence to component input
hashes; unrelated prose changes need not invalidate iOS evidence. Changed
component inputs require a new candidate and reassessment. Attach an exported
IPA hash with `--artifact`. Record automated, signed-simulator, physical-device
and maintainer-confirmed evidence distinctly; skipped, waived and unverified
are not passes. Preserve source/build, archive and matching dSYMs privately;
put a concise sanitized release entry in `docs/appstore/README.md`. Never infer
submission or release from tests, an archive upload or a Git merge.

For **site releases**, `bun run build` writes a local source/output manifest.
`deploy-site.sh --skip-build` refuses stale inputs or modified output; it then
waits for CloudFront completion and compares live page/asset bytes. Supply
`--verify-path <exported-file>` for each changed route, in addition to default
home/privacy/discovery/JS/CSS probes. Receipts live under Git's private
`pulshealth/deployments/` directory. `--dry-run` performs no cloud writes;
`--no-invalidation` records **uploaded-unverified**, never verified completion.
The public source tree and deployment checkout must be clean. Site deployment
is still an explicit shipping action, separate from a merge.

For **backend/viewer releases**, follow `docs/hosted-operations.md`, then run
`server/ops/verify-release.py --expected-sha <full-SHA>` from that clean source
checkout on the Docker host, with `PULS_READ_PERF_USER_ID` supplied privately.
The command verifies container health/revisions, runs the existing populated
read/performance suite, rechecks revisions and saves a private receipt. For a
viewer-only deploy select `--service web`. Do not call a release verified from
health probes alone. Migration, backup and restore procedures remain required.

## Developer Certificate of Origin

Every commit must be signed off. Signing off is how you certify the
[Developer Certificate of Origin](https://developercertificate.org/): that you
wrote the change or otherwise have the right to submit it under the project's
Apache-2.0 license, and that you understand the contribution is public. There
is no CLA.

Add the sign-off with `-s`:

```bash
git commit -s -m "ingest: reject batches whose header count exceeds the line total"
```

which appends a trailer to the commit message:

```
Signed-off-by: Your Name <you@example.com>
```

Use your real name and a working email address. Forgot one? `git commit -s
--amend` fixes the last commit; `git rebase --signoff main` fixes a branch.

## Getting set up

Each component has its own README with architecture and details; this is the
short version. Everything runs from a checkout of this repository.

### `PulsHealthSync` (Swift package)

iOS 17+, Swift 6 strict concurrency, no dependencies. Tests are Swift Testing.

```bash
python3 scripts/test-ios.py --ios 27.0 --suite package
```

### `PulsHealth` (iOS app)

The Xcode project is **generated** by [xcodegen](https://github.com/yonaskolb/XcodeGen)
from `project.yml` and is gitignored (XcodeGen copies your Team ID into it),
so run `xcodegen` after cloning and again after adding, removing, or renaming
files. Never edit `project.pbxproj` by hand; project-level changes go in
`project.yml`.

```bash
brew install xcodegen
cd PulsHealth
xcodegen      # also seeds Config/Local.xcconfig from Local.xcconfig.example
xcodebuild build -scheme PulsHealth \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

`Config/Local.xcconfig` is gitignored and holds your `DEVELOPMENT_TEAM`.
Simulator builds work with it empty; device builds need a paid Apple
Developer team because of the HealthKit and background-delivery
entitlements. Never commit a Team ID.

The app-hosted tests need the HealthKit entitlement (they execute every
aggregate function × type combination against HealthKit) and are XCTest:

```bash
python3 scripts/test-ios.py --ios 27.0 --signed --suite app
```

Set `DEVELOPER_DIR` to the intended Xcode installation; the wrapper never
changes global Xcode selection. It always regenerates the app project, creates
an isolated simulator, waits for boot, and saves logs/xcresult/receipt under
Git's private state directory. CI explicitly permits a missing pinned runtime
to be downloaded. Only simulator setup gets one fresh-device retry; test
failures remain failures. Inspect the retained evidence before retrying a job.
For scoped Keychain acceptance, use `--signed --suite app --only-testing
PulsHealthHostedTests/AppModelTests/testScopedKeychainCredentialsSurviveReopenAndUnpairIndividually`
with the test identifier reported by Xcode. A skipped test is not acceptance.
CI uses `--signed` without a developer team, certificate or provisioning
profile. StoreKit lifecycle tests run on iOS 27; the iOS 26.5 runtime has a
known StoreKitTest configuration failure (FB22237318), so only its four
StoreKit fixtures explicitly skip. The pure entitlement race test and all
other app tests still run on both runtimes. See `docs/appstore/subscriptions.md`.
Signed simulator evidence does not establish physical HealthKit/background behavior.


### Go: `server/ingest`, `server/api`, `server/mcp`, `tools/`

Each is its own Go module. Unit tests need no database:

```bash
cd server/ingest && go vet ./... && go test ./...
cd ../api      && go vet ./... && go test ./...
cd ../mcp      && go vet ./... && go test ./...   # against a fake product API
cd ../../tools/puls-export && go vet ./... && go test ./...
```

The protocol corpus is checked against the JSON Schemas, then posted at the
Python reference receiver (both from the repository root):

```bash
(cd tools/protocol-check && go test ./... && go run . ../../docs/protocol/fixtures/*.ndjson)
python3 examples/receivers/python-sqlite/smoke_test.py
```

Integration tests are gated on `DATABASE_URL` and need the schema applied by
the `migrate` service — start that, not `db`. There is no module at
`server/`, so run them from the module directory. CI's `db-integration` job
runs them on every push.

```bash
cd server
cp .env.example .env            # fill in the secrets, see server/README.md
docker compose up -d migrate    # db + schema, nothing else
cd ingest
DATABASE_URL="postgres://postgres:$POSTGRES_PASSWORD@localhost:5432/postgres" \
  go test -run Integration ./...
```

The product API's fixture-writing integration tests additionally require
`PULS_API_WRITE_INTEGRATION_TESTS=1`; never point them at a database you care
about.

### `web` (Next.js viewer)

```bash
cd web
npm ci
npm run check:catalog           # lib/catalog.generated.ts matches docs/protocol/catalog.json
npm run lint && npm run typecheck && npm test && npm run build
npm run dev                     # demo data when DATABASE_URL is unset
```

### `site` (pulshealth.com marketing site)

Built with **bun**, not npm, and distinct from `web/`. It reads
`knowledge-base/`, `blog/`, twelve repository Markdown files and the product
API's OpenAPI document by relative path. Blog metadata is validated strictly;
a shared checker
compares exported pages with their sources after every build and before
deployment (`site/README.md` has the details). Drafts are local-only.

```bash
cd site
bun install
bun run lint && bun run test && bun run build # validated static export
bun run dev                        # localhost:3000
```

`make site-lint`, `make site-build` and `make site-dev` run the same things
from the repository root. `make blog-check` runs lint, blog tests and the
validated build; `blog/BLOG_SYSTEM.md` describes the writing workflow. If you
edited `knowledge-base/`, validate it:

```bash
cd knowledge-base && python3 validate.py    # needs PyYAML and jsonschema
```

### Compose and shell

```bash
# Both variants, with the .env secrets exported: pulling the published
# images, and the developer overlay that builds them from the checkout.
docker compose -f server/docker-compose.yml config --quiet
docker compose -f server/docker-compose.yml -f server/compose.build.yml config --quiet
shellcheck server/db/migrate.sh server/db/migrations/*.sh scripts/*.sh
make dev-up                     # run the whole stack from this checkout
```

The `site` job in `ci.yml` builds the marketing site on its own — it is the
one thing here built with bun, and an unrelated site change must not gate the
server.

When backend checks are selected, CI builds the four app images for
`linux/amd64` (`images` job), so a Dockerfile change is checked before it is merged.
`.github/workflows/release.yml` publishes them to `ghcr.io/pulshealth` on
`v*` tags and on manual runs; the image matrix there, the `images` job in
`ci.yml` and `server/compose.build.yml` must agree on contexts and build args.

## Rules that keep the pieces in step

`CLAUDE.md` at the repository root lists the project's invariants and gotchas
(anchor-after-ack, canonical units, epoch-milliseconds everywhere, why
aggregates upsert and raw samples never do, what a locked device means for
background work, and more). It is written for AI coding agents but it is the
best contributor documentation in the repository; read it before touching
the sync engine or the ingest path.

Two rules deserve repeating here because they cross component boundaries:

**The wire format changes on both sides at once.** Every change to the NDJSON
batch — a new line type, a new field, a changed unit — touches all of these
in the same pull request:

- client: `PulsHealthSync/Sources/PulsHealthSync/Models/SyncModels.swift` and
  `Serialization/NDJSONEncoder.swift`;
- server: `server/ingest/parse.go` and `server/ingest/store.go`;
- schema: a new `NNN_name.sql` under `server/db/migrations/`;
- tests: the fixtures in `server/ingest/parse_test.go`;
- docs: the curl example in `server/README.md`;
- protocol: the spec `docs/protocol/README.md`, the JSON Schemas in
  `docs/protocol/schema/`, and the fixture corpus in `docs/protocol/fixtures/`
  with its `.expected.json` counts (`tools/protocol-check` and the Python
  receiver's smoke test fail until they agree);
- for a catalog change (a new type, a changed unit): the rendered vocabulary
  `docs/protocol/catalog.json` and `web/lib/catalog.generated.ts`, both
  regenerated rather than edited (`docs/protocol/catalog.md`).

The header's `schemaVersion` (and `X-Puls-Protocol`) moves only for a change
a v1 receiver written from the spec would reject, such as a new sample kind or
line type; new optional fields, type identifiers and read endpoints keep it.
The server deploys first: an old server rejects batches carrying new line
types with a 400, and the client never retries 4xx and leaves its anchors in
place, so nothing is lost, but syncing stalls until the server is updated.

**Schema changes are new files; applied files are immutable.** The Compose
`migrate` service applies `server/db/migrations/` in order on every
`docker compose up -d` and records each file in `schema_migrations` with its
checksum, so new DDL goes in a new `NNN_name.sql` — never into a file that has
already been applied (the migrator refuses a changed checksum). Only files that
are `CREATE OR REPLACE` by design carry a first line of `-- puls:rerun` and are
re-applied when they change. Say so in `server/README.md` when a change must
land before the ingest build that depends on it (see "Schema migrations"
there).

## Before you open a pull request

- Run the applicable checks for every component you touched (commands above). CI runs
  the Go, web, site, Compose, shell, and workflow checks on Ubuntu and the
  Swift package and app tests on macOS.
- If you changed `PulsHealth/project.yml`, re-run `xcodegen` and make sure
  the generated project still builds; `project.pbxproj` itself is not tracked.
- If you changed the wire format, walk the list above and tick the box in the
  pull request template.
- Run `scripts/check-public-tree.sh`. It fails on classes of private content
  (tailnet hostnames, personal mailboxes, home directories, Apple Team IDs);
  the same check runs in CI.
- Update the documentation that describes what you changed: the component
  README, the root README, or the invariants in `CLAUDE.md`.
- Sign off every commit.

Small, focused pull requests are reviewed faster than large ones. If a change
needs a schema migration and a client change, say in the description which
order they must ship in.

## Style

- **Swift:** Swift 6 language mode with strict concurrency; `HealthSyncEngine`,
  `SyncStateStore`, and `SyncEventLog` are actors and views reach them through
  the `@MainActor` `AppModel`. Gate new OS features with `#available` the way
  existing code does (iOS 18 for State of Mind and effort scores, iOS 26 for
  `BGContinuedProcessingTask`); an API only in the iOS 27
  SDK also needs `#if compiler(>=6.4)`, because CI still builds with Xcode
  26.5. Only construct aggregate
  queries from `HealthTypeCatalog.allowedAggregateFunctions(for:)`; illegal
  combinations crash inside HealthKit.
- **Go:** `gofmt`, `go vet`, and the race detector clean. Dependencies are
  few and deliberate — `pgx` for the servers, `go-qrcode` in ingest, the MCP
  SDK in `server/mcp`, a JSON Schema validator in `tools/protocol-check` — so
  think twice before adding one.
- **TypeScript:** `eslint` with zero warnings and `tsc --noEmit` clean.
- **Shell:** `shellcheck` clean, `set -euo pipefail`.
- **SQL:** idempotent DDL, and predicates on compressed hypertables must
  include `start_ts` (see the gotchas in `CLAUDE.md`).
- Commit messages: a short imperative subject with a component prefix
  (`ingest:`, `app:`, `sync:`, `web:`, `site:`, `db:`, `docs:`), a body that
  says why.

## Reporting bugs and security problems

Use the issue templates for bugs and feature requests; there is also a
template for people implementing their own receiver for the sync protocol.
Read the FAQ in the root README first: most "the data is late" reports are
HealthKit behaviour, not bugs.

Security problems go through private vulnerability reporting, never the
issue tracker. See `SECURITY.md`.

This project follows the Contributor Covenant; see `CODE_OF_CONDUCT.md`.
