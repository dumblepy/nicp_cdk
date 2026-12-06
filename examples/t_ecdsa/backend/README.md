# Nim Backend

This canister is built with `nicp build` or `nicp dev` and deployed through `icp-cli`.

## Overview

- `backend/canister.yaml` runs the Nim build script.
- `backend/config.nims` configures the WASM32/WASI toolchain.
- `backend/backend.did` defines the canister interface.

## Source Code

The entry point is [`backend/src/main.nim`](./src/main.nim).

## Build Output

Use `nicp dev --opt` for stronger size optimization without release compilation. All modes require Binaryen (`wasm-opt`) and `ic-wasm`.

When `ICP_WASM_OUTPUT_PATH` is set, only the completed WASM is published there; otherwise it is written to `main.wasm` in the invocation directory.
