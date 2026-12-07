#!/usr/bin/env bash
# Lightweight regression checks; actionlint is also recommended before changes.
set -euo pipefail
cd "$(dirname "$0")/../.."
ci=.github/workflows/ci.yml
prepare=.github/workflows/prepare-app-image.yml
publish=.github/workflows/publish-app-image.yml
app=.github/workflows/app-image.yml
for workflow in "$ci" "$prepare" "$publish" "$app"; do
  if grep -En '^[[:space:]]*if:[[:space:]]+!' "$workflow"; then
    echo "Bare YAML negation in $workflow" >&2
    exit 1
  fi
  # Shell quotes inside an unquoted YAML run scalar do not protect ': '.
  # Require a block scalar or a YAML-quoted scalar in that case.
  if grep -En "^[[:space:]]*run:[[:space:]]+[^[:space:]|>\"'][^:]*:[[:space:]]" "$workflow"; then
    echo "Ambiguous YAML run scalar in $workflow; use run: |" >&2
    exit 1
  fi
  while IFS= read -r action; do
    case "$action" in
      actions/checkout@v7|docker/setup-buildx-action@v4|docker/build-push-action@v7|./.github/workflows/prepare-app-image.yml|./.github/workflows/publish-app-image.yml) ;;
      *) echo "Unreviewed action: $action" >&2; exit 1 ;;
    esac
  done < <(sed -nE 's/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*([^[:space:]]+).*$/\2/p' "$workflow")
done
grep -Fq 'needs: [prepare-app-image, publish-app-image]' "$ci"
grep -Fq 'always() && !cancelled()' "$ci"
grep -Fq 'docker compose up -d --no-build --wait' "$ci"
grep -Fq 'app ./runTest.sh' "$ci"
grep -Fq 'scope=nicp-cdk-anvil' "$ci"
grep -Fq 'pull "$DIGEST_REF" "$PLATFORM"' "$ci"
grep -Fq 'cancel-in-progress: false' "$publish"
grep -Fq 'mode=max,ignore-error=true' "$publish"
grep -Fq 'APP_IMAGE_REFRESH_EPOCH' "$publish"
grep -Fq 'APP_PR_PUBLISH_ENABLED' "$prepare"
grep -Fq 'bootstrap_candidate' "$app"
if grep -Eq '^[[:space:]]*packages: write' "$prepare"; then exit 1; fi
if grep -Eq 'pull_request_target|^[[:space:]]*environment:|APP_PR_GHCR_(USER|TOKEN)' "$ci" "$prepare" "$publish" "$app"; then exit 1; fi
if grep -Eq '^[[:space:]]*build:' compose.ci.yaml; then exit 1; fi
grep -Fq 'image: local/app:ci' compose.ci.yaml
grep -Fq 'image: local/anvil:ci' compose.ci.yaml
grep -Fq 'context: docker/app' compose.yaml
echo 'CI workflow contract selftest passed'
