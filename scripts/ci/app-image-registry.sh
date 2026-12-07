#!/usr/bin/env bash
# Exit 0=manifest found, 3=explicit manifest miss, 4=authorization, 5=other error.
# stdout on success is exclusively a validated repository@digest reference.
set -euo pipefail

valid_tag() {
  [[ "$1" =~ ^ghcr\.io/[a-z0-9._-]+/[a-z0-9._-]+:[a-z0-9_][a-z0-9_.-]{0,127}$ ]]
}
valid_digest() {
  [[ "$1" =~ ^ghcr\.io/[a-z0-9._-]+/[a-z0-9._-]+@sha256:[0-9a-f]{64}$ ]]
}
auth_error() {
  grep -Eqi 'unauthorized|authentication required|denied|forbidden|(^|[^0-9])(401|403)([^0-9]|$)' <<<"$1"
}
login() {
  local attempt output
  if [[ -z "${GHCR_TOKEN:-}" || -z "${GHCR_USER:-}" ]]; then
    echo "::error::registry credential is missing" >&2
    return 4
  fi
  for attempt in 1 2 3; do
    if output="$(printf '%s' "$GHCR_TOKEN" | timeout 60 docker login ghcr.io -u "$GHCR_USER" --password-stdin 2>&1)"; then
      return 0
    fi
    if auth_error "$output"; then
      echo "::error::registry login authorization failed" >&2
      return 4
    fi
    echo "registry login attempt $attempt failed" >&2
    (( attempt == 3 )) || sleep "$((attempt * 3))"
  done
  echo "::error::registry login failed after retry" >&2
  return 5
}
probe() {
  local ref="$1" attempt output digest repo
  valid_tag "$ref" || { echo "invalid image tag: $ref" >&2; return 5; }
  for attempt in 1 2 3; do
    if output="$(timeout 60 docker buildx imagetools inspect "$ref" 2>&1)"; then
      digest="$(awk '$1 == "Digest:" { print $2; exit }' <<<"$output")"
      repo="${ref%:*}"
      valid_digest "$repo@$digest" || { echo "invalid registry digest for $ref" >&2; return 5; }
      printf '%s\n' "$repo@$digest"
      return 0
    fi
    if auth_error "$output"; then
      echo "::error::registry authorization failed for $ref" >&2
      return 4
    fi
    if grep -Eqi 'manifest unknown|manifest_unknown|name unknown|name_unknown|manifest[^[:cntrl:]]*not found|^ERROR: ghcr\.io/[^[:space:]]+: not found$' <<<"$output"; then
      echo "registry manifest miss: $ref" >&2
      return 3
    fi
    echo "registry probe attempt $attempt failed for $ref: $output" >&2
    (( attempt == 3 )) || sleep "$((attempt * 3))"
  done
  echo "::error::registry unavailable or unexpected response for $ref" >&2
  return 5
}

case "${1:-}" in
  login) [[ $# == 1 ]] && login ;;
  probe) [[ $# == 2 ]] && probe "$2" ;;
  pull)
    [[ $# == 3 ]] && valid_digest "$2" && [[ "$3" == "linux/amd64" || "$3" == "linux/arm64" ]] || exit 5
    for attempt in 1 2 3; do
      if timeout 1200 docker pull --platform "$3" "$2"; then
        docker tag "$2" local/app:ci
        exit 0
      fi
      (( attempt == 3 )) || sleep "$((attempt * 3))"
    done
    echo "::error::digest pull failed; refusing to substitute another image" >&2
    exit 5
    ;;
  *) echo "usage: $0 login | probe TAG | pull DIGEST_REF PLATFORM" >&2; exit 2 ;;
esac
