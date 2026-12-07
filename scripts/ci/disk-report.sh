#!/usr/bin/env bash
# Record comparable disk measurements for CI diagnostics.
#
# Usage: scripts/ci/disk-report.sh [label] [json-output-path]
#
#   scripts/ci/disk-report.sh before-build
#     Human-readable report only.
#
#   scripts/ci/disk-report.sh before-build .ci-metrics/disk-before.json
#     Human-readable report plus a machine-readable snapshot that
#     `scripts/ci/summary.sh` reads to build the job summary.
#
# A missing Docker daemon is not an error (the JSON fields are null); a
# missing jq is an error only when a JSON output path is requested.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
label="${1:-snapshot}"
json_path="${2:-}"

printf '===== disk report: %s =====\n' "$label"
df -h / || true

docker_system_df=""
buildx_du=""
if command -v docker >/dev/null 2>&1; then
	printf '\n--- docker system df ---\n'
	docker_system_df="$(docker system df 2>/dev/null || true)"
	printf '%s\n' "$docker_system_df"
	printf '\n--- docker buildx du ---\n'
	buildx_du="$(docker buildx du 2>/dev/null || true)"
	printf '%s\n' "$buildx_du"
fi

printf '\n--- repository caches ---\n'
for path in \
	"${REPO_ROOT}/.ci-cache" \
	"${REPO_ROOT}/src/canister/.icp" \
	"${REPO_ROOT}/.pnpm-store"; do
	if [[ -e "$path" ]]; then
		du -sh "$path" 2>/dev/null || true
	fi
done

if [[ -z "$json_path" ]]; then
	printf '===== end disk report: %s =====\n' "$label"
	exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
	printf 'error: jq is required to write %s\n' "$json_path" >&2
	exit 1
fi

# `df -Pk /` gives portable 1024-byte blocks: size, used, available, capacity.
df_line=""
if df_output="$(df -Pk / 2>/dev/null)"; then
	df_line="$(awk 'NR==2 { gsub(/%/, "", $5); print $2, $3, $4, $5 }' <<<"$df_output")"
fi
size_kb="$(awk '{print $1}' <<<"$df_line")"
used_kb="$(awk '{print $2}' <<<"$df_line")"
avail_kb="$(awk '{print $3}' <<<"$df_line")"
used_pct="$(awk '{print $4}' <<<"$df_line")"

# Print a JSON number for a KB value, or null when the measurement is absent.
kb_to_gb() {
	awk -v kb="$1" 'BEGIN {
		if (kb ~ /^[0-9]+$/) printf "%.2f\n", kb / 1048576;
		else print "null";
	}'
}

int_or_null() {
	if [[ "$1" =~ ^[0-9]+$ ]]; then
		printf '%s\n' "$1"
	else
		printf 'null\n'
	fi
}

cache_exists() {
	if [[ -e "$REPO_ROOT/$1" ]]; then printf 'true\n'; else printf 'false\n'; fi
}

cache_size() {
	if [[ -e "$REPO_ROOT/$1" ]]; then
		du -sh "$REPO_ROOT/$1" 2>/dev/null | awk '{print $1}' || true
	fi
}

json="$(
	jq -n \
		--arg label "$label" \
		--arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
		--argjson sizeGb "$(kb_to_gb "$size_kb")" \
		--argjson usedGb "$(kb_to_gb "$used_kb")" \
		--argjson freeGb "$(kb_to_gb "$avail_kb")" \
		--argjson usedPercent "$(int_or_null "$used_pct")" \
		--arg dockerSystemDf "$docker_system_df" \
		--arg buildxDu "$buildx_du" \
		--argjson ciCacheExists "$(cache_exists '.ci-cache')" \
		--arg ciCacheSize "$(cache_size '.ci-cache')" \
		--argjson icpCacheExists "$(cache_exists 'src/canister/.icp')" \
		--arg icpCacheSize "$(cache_size 'src/canister/.icp')" \
		--argjson pnpmStoreExists "$(cache_exists '.pnpm-store')" \
		--arg pnpmStoreSize "$(cache_size '.pnpm-store')" \
		'{
			label: $label,
			timestamp: $timestamp,
			rootFilesystem: {
				sizeGb: $sizeGb,
				usedGb: $usedGb,
				freeGb: $freeGb,
				usedPercent: $usedPercent
			},
			dockerSystemDf: (if $dockerSystemDf == "" then null else $dockerSystemDf end),
			buildxDu: (if $buildxDu == "" then null else $buildxDu end),
			caches: {
				".ci-cache": {
					exists: $ciCacheExists,
					size: (if $ciCacheSize == "" then null else $ciCacheSize end)
				},
				"src/canister/.icp": {
					exists: $icpCacheExists,
					size: (if $icpCacheSize == "" then null else $icpCacheSize end)
				},
				".pnpm-store": {
					exists: $pnpmStoreExists,
					size: (if $pnpmStoreSize == "" then null else $pnpmStoreSize end)
				}
			}
		}'
)"

mkdir -p -- "$(dirname -- "$json_path")"
printf '%s\n' "$json" >"$json_path"
printf '\nwrote JSON snapshot: %s\n' "$json_path"
printf '===== end disk report: %s =====\n' "$label"
