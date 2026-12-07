#!/usr/bin/env bash
# Free GitHub-hosted runner disk space only when it is actually low.
#
# The previous version always removed every SDK directory and ran
# `docker system prune -af`. On the measured run the prune reclaimed only
# 938 MB, while the SDK deletion took ~3.5 minutes. This version:
#   - checks free space first
#   - deletes the largest SDK directories one at a time and stops as soon as the
#     threshold is met
#   - runs the Docker prune only if it is still needed
#
# Environment:
#   MIN_FREE_GB  desired free space (default: 30)
#   FORCE=1      enter the cleanup path even if free space is already sufficient
#   DRY_RUN=1    print what would be removed without deleting anything
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
MIN_FREE_GB="${MIN_FREE_GB:-30}"
FORCE="${FORCE:-0}"
DRY_RUN="${DRY_RUN:-0}"

free_gb() {
	df --output=avail -BG / | awk 'NR==2 { gsub(/G/, "", $1); print $1 }'
}

remove_path() {
	local path="$1"
	[[ -e "$path" ]] || return 0
	local started=$SECONDS size=""
	if [[ "$DRY_RUN" == "1" ]]; then
		size="$(du -sh "$path" 2>/dev/null | awk '{print $1}' || true)"
		printf 'DRY-RUN: would remove %s (%s)\n' "$path" "${size:-unknown}"
		return 0
	fi
	if command -v sudo >/dev/null 2>&1; then
		sudo rm -rf "$path"
	else
		rm -rf "$path"
	fi
	printf 'Removed %s in %ss; free now %s GB\n' \
		"$path" "$((SECONDS - started))" "$(free_gb)"
}

before="$(free_gb)"
printf 'Free disk before cleanup: %s GB (threshold: %s GB)\n' "$before" "$MIN_FREE_GB"

if [[ "$FORCE" != "1" ]] && ((before >= MIN_FREE_GB)); then
	echo "Disk space is sufficient; skipping SDK removal and docker prune."
	exit 0
fi

# Largest first. Stop as soon as the threshold is reached so ghc/CodeQL are
# kept when deleting Android + dotnet is already enough.
for path in \
	/usr/local/lib/android \
	/opt/hostedtoolcache/CodeQL \
	/usr/share/dotnet \
	/opt/ghc; do
	if [[ "$FORCE" != "1" && "$DRY_RUN" != "1" ]] && (($(free_gb) >= MIN_FREE_GB)); then
		break
	fi
	remove_path "$path"
done

if [[ "$DRY_RUN" == "1" ]]; then
	if (($(free_gb) < MIN_FREE_GB)); then
		echo "DRY-RUN: would run docker system prune -af"
	fi
	exit 0
fi

if [[ "$FORCE" == "1" ]] || (($(free_gb) < MIN_FREE_GB)); then
	echo "Still below the threshold or FORCE=1; pruning unused Docker images/build cache."
	docker system prune -af || true
else
	echo "Free space threshold reached; skipping docker system prune."
fi

bash "${REPO_ROOT}/scripts/ci/disk-report.sh" "after-free-disk"
printf 'Free disk after cleanup: %s GB\n' "$(free_gb)"
