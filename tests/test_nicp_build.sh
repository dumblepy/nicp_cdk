#!/usr/bin/env bash
# Exercise CLI routing and publication without recompiling each negative case.
# Existing Testament tests deploy real canisters.
set -euo pipefail
nicp_bin="$(command -v nicp)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tools="$work/bin"
project="$work/project with spaces"
caller="$project/backend"
mkdir -p "$tools" "$caller/src" "$caller/out dir"
touch "$project/project.nimble" "$caller/src/main.nim" "$caller/backend.did"
printf unrelated >"$project/keep.wasm"
printf unrelated >"$project/keep.wat"
export TRACE="$work/trace"
export NICP_SKIP_WASI2IC=0 FAIL_STAGE=""
cat >"$tools/mock" <<'SH'
#!/bin/bash
set -eu
tool="${0##*/}"
stage="$tool"
out=""
case "$tool" in
  nim)
    for arg in "$@"; do
      case "$arg" in -o:*) out="${arg#-o:}";; esac
    done
    ;;
  wasi2ic) out="$2";;
  wasm-opt) out="$4";;
  ic-wasm) out="$3"; stage="$4";;
esac
printf '%s|%s\n' "$stage" "$*" >>"$TRACE"
[[ -n "$out" ]]
if [[ "$stage" == "$FAIL_STAGE" ]]; then
  printf partial >"$out"
  exit 37
fi
printf '%s' "$stage" >"$out"
SH
chmod +x "$tools/mock"
for tool in nim wasi2ic wasm-opt ic-wasm; do
  cp "$tools/mock" "$tools/$tool"
done
cd "$caller"
export ICP_WASM_OUTPUT_PATH="out dir/result.wasm"
output="$caller/$ICP_WASM_OUTPUT_PATH"
run() { PATH="$tools" "$nicp_bin" "$@"; }
assert_clean() {
  [[ -z "$(find "$caller" -type d -name '.nicp-build-*' -print -quit)" ]]
  [[ "$(cat "$project/keep.wasm")" == unrelated ]]
  [[ "$(cat "$project/keep.wat")" == unrelated ]]
}
check_mode() {
  local flag="$1" release="$2"
  shift 2
  : >"$TRACE"
  run "$@"
  [[ "$(cut -d'|' -f1 "$TRACE" | paste -sd, -)" == "nim,wasi2ic,wasm-opt,shrink,metadata" ]]
  grep -F "wasm-opt|$flag " "$TRACE"
  if [[ "$release" == yes ]]; then
    grep -F "nim|c -d:release " "$TRACE"
  else
    if grep -F -- "-d:release" "$TRACE"; then exit 1; fi
  fi
  [[ "$(cat "$output")" == metadata ]]
  assert_clean
}
check_mode -O1 no dev
check_mode -Oz no dev --opt
check_mode -O3 yes build
for stage in nim wasi2ic wasm-opt shrink metadata; do
  export FAIL_STAGE="$stage"
  printf previous >"$output"
  : >"$TRACE"
  if run dev; then echo "unexpected success at $stage" >&2; exit 1; else code=$?; fi
  [[ "$code" == 37 && "$(cat "$output")" == previous ]]
  assert_clean
done
export FAIL_STAGE=""
mv "$tools/wasm-opt" "$tools/wasm-opt.disabled"
: >"$TRACE"
if run dev; then exit 1; fi
[[ ! -s "$TRACE" && "$(cat "$output")" == previous ]]
mv "$tools/wasm-opt.disabled" "$tools/wasm-opt"
export NICP_SKIP_WASI2IC=1
rm "$tools/wasi2ic"
: >"$TRACE"
run dev
[[ "$(cut -d'|' -f1 "$TRACE" | paste -sd, -)" == "nim,wasm-opt,shrink,metadata" ]]
assert_clean
export ICP_WASM_OUTPUT_PATH="$caller/absolute path.wasm"
run dev
[[ "$(cat "$ICP_WASM_OUTPUT_PATH")" == metadata ]]
unset ICP_WASM_OUTPUT_PATH
run dev
[[ "$(cat main.wasm)" == metadata ]]
for old in developmentBuild productionBuild; do
  : >"$TRACE"
  if run "$old"; then exit 1; fi
  [[ ! -s "$TRACE" ]]
done
for option in --wasm-opt=o1 --shrink --nim-opt=size; do
  : >"$TRACE"
  if run dev "$option"; then exit 1; fi
  [[ ! -s "$TRACE" ]]
done
: >"$TRACE"
if run build --opt; then exit 1; fi
[[ ! -s "$TRACE" ]]
run dev --help
run build --help
assert_clean
echo "nicp build CLI regression passed"
