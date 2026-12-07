#!/usr/bin/env bash
# Report disk usage without traversing application state or credentials.
set -euo pipefail
printf '===== disk report: %s =====\n' "${1:-snapshot}"
df -h /
if command -v docker >/dev/null 2>&1; then
  docker system df || true
  docker buildx du || true
fi
