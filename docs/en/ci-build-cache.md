# CI app toolchain image cache (Issue #138)

CI uses a content-keyed app toolchain image in GHCR. An image hit skips app
Buildx build/load/cache export; the test runner pulls the resolved digest and
tags it local/app:ci. Anvil uses a separate GHA cache scope. The test runner
runs the existing runTest.sh against the current checkout. Local development
continues to use docker compose up --build (compose.yaml).

## GitHub Free setup

- Repository Settings → Actions → General: default Workflow permissions
  read-only; do not send write tokens or secrets to fork workflows.
- GHCR packages ghcr.io/dumblepy/nicp_cdk-app and
  ghcr.io/dumblepy/nicp_cdk-app-pr: Settings → Manage Actions access,
  grant this repository Write (not Admin). Check visibility and actual
  effective permissions. A public repository does not imply public packages.
- No PAT, extra user, custom secret, required variable or protected
  Environment is needed. First publication creates a package if the registry
  reports an explicit miss. If authorization fails on a missing candidate
  package, the owner can dispatch App Toolchain Image with
  bootstrap_candidate=true; for a missing main package use bootstrap_main=true
  on main. The workflow must be registered on the default branch first.
  Set only one bootstrap input. Verify package Actions access afterwards.
  Bootstrap tags are never used for CI.
- GitHub's current Container registry storage and bandwidth policy is free;
  Actions usage/cache limits and future pricing changes are separate.

## Trust model (important)

The shared repository GITHUB_TOKEN can write both packages. Branch scopes
and admin eligibility checks are **not** credential-level ACLs. Trust every
direct repository writer; external contributors use fork PRs. An attacker
with repository write access can modify workflow code. Main never imports
candidate images/caches in the intended workflow. PR publication requires
same-repo head, verified human sender/actor/triggering actor/author and
administrator checks. Unverified actors, bots and forks use read-only
main image or local build. Do not use pull_request_target to build untrusted
code. If strict isolation is needed, redesign with a separately protected
publisher/credential and review write access before using this model.

## Cache keys and refresh

The SHA-256 identity includes schema, docker/app context relative paths,
modes and contents, Dockerfile, explicit build args, app target, linux/amd64
and optional APP_IMAGE_REFRESH_EPOCH. The same checkout is used by all jobs.
Source-only changes do not invalidate it. Branch scopes are a hash of
repository + head branch, not a PR number. Main reads only main; eligible
branches read main and their own branch candidate. Scope writes are
serialized and re-probed under lock. No legacy tags are assumed.

Set repository variable APP_PR_PUBLISH_ENABLED=false to disable candidate
publication (not an ACL restriction). Change APP_IMAGE_REFRESH_EPOCH to
refresh mutable upstream dependencies, including the layer-cache namespace;
then dispatch CI or App Toolchain Image on main. A dispatch without an
epoch change is a normal lookup. Tags are not complete reproducible build
identities because upstream installers and base tags can change.

## Errors, rollback, verification

Registry helper exit 0=hit, 3=explicit miss, 4=authorization, 5=other error.
Read-only PR authorization failures can fall back locally without registry
cache; a publisher authorization error or transport failure fails explicitly.
Cache export is best-effort; image publication must succeed. No alternate
image is substituted on a failed digest pull. Local fallback does not push.

Disk cleanup runs only as needed on GitHub-hosted runners; 40 GB cleanup
target and 30 GB cold-build minimum are initial reference values, pending
measurement. Do not cache identities, network state or secret material.
Anvil and existing CDK quality gates remain independent of the app cache.
The current app Dockerfile downloads an arm64 nimlangserver despite amd64
WASI SDK/Node; this pre-existing issue is not changed by cache migration.

Run locally: bash scripts/ci/selftest.sh, actionlint (if installed),
docker compose -f compose.ci.yaml config. For rollback use the prior CI
bake workflow (with separate app/Anvil GHA scopes), not an authorization
error treated as a miss. Disable candidate publication separately with
APP_PR_PUBLISH_ENABLED=false.

Before declaring #138 complete, record actual package ACL/visibility,
first publish/bootstrap, cold/warm and source-only runs, Dockerfile change,
refresh, fork/bot, branch dispatch, concurrent publish, failed tests,
main merge, disk usage, cache import/export and full existing CI results.
Compare against baseline from this repository, not synoria-wallet timings.
Stage refactoring, additional test artifact caches and cleanup policy
remain measurement-driven follow-up work; do not delete shared digests or
active branch/main tags. Start retention cleanup in dry-run mode.

Reference: synoria-wallet main d66af810417a15cf1feea0e402ae3eaebf757e8f,
Issue #101 and nicp_cdk Issue #138.
