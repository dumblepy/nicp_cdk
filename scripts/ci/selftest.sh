#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
for script in scripts/ci/*.sh; do bash -n "$script"; done
python3 scripts/ci/app-image-key.py selftest
python3 scripts/ci/app-image-trust.py selftest
bash scripts/ci/app-image-registry-selftest.sh
bash scripts/ci/check-workflow-contract.sh
