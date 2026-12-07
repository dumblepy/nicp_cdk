#!/usr/bin/env bash
set -euo pipefail
minimum="${1:?required free GB}"
[[ "$minimum" =~ ^[0-9]+$ ]]
free_gb=$(df --output=avail -BG / | awk 'NR==2 {gsub(/G/, "", $1); print $1}')
if ((free_gb < minimum)); then
  echo "::error::Only $free_gb GB free; app build requires $minimum GB"
  exit 1
fi
