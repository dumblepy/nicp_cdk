#!/usr/bin/env bash
# Exercise real registry helper code with a stub Docker CLI, never the network.
set -euo pipefail
helper="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/app-image-registry.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/docker" <<'MOCK'
#!/usr/bin/env bash
case "$MOCK_RESPONSE" in
  hit) printf 'Name: %s\nDigest: sha256:%064d\n' "$*" 1 ;;
  miss) echo 'ERROR: ghcr.io/owner/repo-app:v2-test: not found' >&2; exit 1 ;;
  denied) echo 'ERROR: denied: requested access to the resource is denied' >&2; exit 1 ;;
  transient) echo 'ERROR: connection reset by peer' >&2; exit 1 ;;
  invalid) echo 'Digest: sha256:bad' ;;
  login-ok) cat >/dev/null ;;
  pull-ok) printf '%s\n' "$*" >> "$MOCK_LOG" ;;
  *) exit 10 ;;
esac
MOCK
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/sleep"
chmod +x "$tmp/docker" "$tmp/sleep"
export PATH="$tmp:$PATH"
ref="ghcr.io/owner/repo-app:v2-test"
digest="ghcr.io/owner/repo-app@sha256:$(printf '%064d' 1)"
export GHCR_USER=mock GHCR_TOKEN=mock
assert_status() {
  local expected="$1" status=0
  shift
  bash "$helper" "$@" >"$tmp/out" 2>"$tmp/err" || status=$?
  [[ "$status" == "$expected" ]] || { cat "$tmp/err" >&2; echo "expected $expected got $status" >&2; exit 1; }
}
export MOCK_RESPONSE=hit
assert_status 0 probe "$ref"
[[ "$(cat "$tmp/out")" == "$digest" ]]
export MOCK_RESPONSE=miss
assert_status 3 probe "$ref"
export MOCK_RESPONSE=denied
assert_status 4 probe "$ref"
assert_status 4 login
export MOCK_RESPONSE=transient
assert_status 5 probe "$ref"
assert_status 5 login
export MOCK_RESPONSE=invalid
assert_status 5 probe "$ref"
assert_status 5 probe 'other.example/owner/app:tag'
export MOCK_RESPONSE=login-ok
assert_status 0 login
export MOCK_RESPONSE=pull-ok MOCK_LOG="$tmp/log"
assert_status 0 pull "$digest" linux/amd64
grep -Fx "pull --platform linux/amd64 $digest" "$MOCK_LOG"
grep -Fx "tag $digest local/app:ci" "$MOCK_LOG"
echo "app image registry helper selftest passed"
