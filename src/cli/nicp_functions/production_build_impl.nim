import ./wasm_build

proc build*(): int =
  ## Production build: -d:release, -O3 and shrink.
  compileWasm(release = true, wasmOpt = woO3)
