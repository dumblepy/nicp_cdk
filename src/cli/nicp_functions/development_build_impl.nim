import ./wasm_build

proc dev*(opt = false): int =
  ## Development build: -O1 + shrink; --opt selects -Oz + shrink.
  compileWasm(release = false, wasmOpt = (if opt: woOz else: woO1))
