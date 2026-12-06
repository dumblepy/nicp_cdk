import std/[monotimes, os, osproc, tempfiles, times]

type WasmOptLevel* = enum
  woO1, woOz, woO3

const WasmOptFlags: array[WasmOptLevel, string] = ["-O1", "-Oz", "-O3"]

proc findProjectRoot(startDir: string): string =
  var dir = startDir
  while true:
    if fileExists(dir / "icp.yaml") or fileExists(dir / "dfx.json"):
      return dir

    for path in walkFiles(dir / "*.nimble"):
      if splitFile(path).name != "nicp_cdk":
        return dir

    if fileExists(dir / "backend" / "canister.yaml"):
      return dir
    let parent = parentDir(dir)
    if parent == dir:
      break
    dir = parent
  return startDir

proc resolveProjectName(projectDir: string): string =
  for pattern in [projectDir / "*.nimble", projectDir / "*.did"]:
    for path in walkFiles(pattern):
      if splitFile(path).name == "nicp_cdk":
        continue
      return splitFile(path).name
  return ""

proc resolveMainPath(projectDir: string, projectName: string): string =
  let candidates = [
    projectDir / "src" / "main.nim",
    projectDir / "backend" / "src" / "main.nim",
    projectDir / "src" / (projectName & "_backend") / "main.nim",
  ]

  for candidate in candidates:
    if fileExists(candidate):
      return candidate

  return ""

proc resolveOutputPath(projectDir: string): string =
  let outputPath = getEnv("ICP_WASM_OUTPUT_PATH")
  if outputPath.len > 0:
    return absolutePath(outputPath, projectDir)
  return projectDir / "main.wasm"

proc resolveCandidPath(projectDir, originalDir: string, projectName: string): string =
  let candidates = [
    originalDir / "backend.did",
    projectDir / "backend.did",
    projectDir / "backend" / "backend.did",
    projectDir / (projectName & ".did"),
    originalDir / (projectName & ".did"),
  ]

  for candidate in candidates:
    if fileExists(candidate):
      return candidate

  return ""

proc ensureParentDir(path: string) =
  let dir = parentDir(path)
  if dir.len > 0 and not dirExists(dir):
    createDir(dir)

proc runStage(label: string; args: openArray[string]; output: string): int =
  let started = getMonoTime()
  let command = quoteShellCommand(args)
  echo command
  let (log, code) = execCmdEx(command)
  let elapsed = (getMonoTime() - started).inMilliseconds
  if code != 0:
    stderr.writeLine(label & " failed (" & $elapsed & " ms, exit " & $code & ")")
    if log.len > 0:
      stderr.writeLine(log)
    return code
  if not fileExists(output) or getFileSize(output) == 0:
    stderr.writeLine(label & " did not produce a non-empty output: " & output)
    return 1
  echo label, ": ", elapsed, " ms, ", getFileSize(output), " bytes"
  return 0

proc compileWasmImpl(release: bool; wasmOpt: WasmOptLevel): int =
  let started = getMonoTime()
  let originalDir = getCurrentDir()
  let projectDir = findProjectRoot(originalDir)
  let projectName = resolveProjectName(projectDir)
  let mainPath = resolveMainPath(projectDir, projectName)
  let candidPath = resolveCandidPath(projectDir, originalDir, projectName)
  let outputPath = resolveOutputPath(originalDir)
  let skipWasi2ic = getEnv("NICP_SKIP_WASI2IC") == "1"

  if mainPath.len == 0:
    stderr.writeLine("Error: main.nim not found in the project.")
    return 1
  if candidPath.len == 0:
    stderr.writeLine("Error: backend.did not found in the project.")
    return 1

  # Resolve tools before changing cwd or touching build outputs.
  let nimPath = findExe("nim")
  let wasmOptPath = findExe("wasm-opt")
  let icWasmPath = findExe("ic-wasm")
  let wasi2icPath = if skipWasi2ic: "" else: findExe("wasi2ic")
  for (name, path) in [("nim", nimPath), ("wasm-opt", wasmOptPath),
                       ("ic-wasm", icWasmPath), ("wasi2ic", wasi2icPath)]:
    if name == "wasi2ic" and skipWasi2ic:
      continue
    if path.len == 0:
      stderr.writeLine("Error: " & name & " not found on PATH." &
        (if name == "wasm-opt": " Install Binaryen." else: ""))
      return 1

  # Keep intermediate files on the destination filesystem. Only publish
  # the final artifact after every command succeeds.
  ensureParentDir(outputPath)
  let workDir = createTempDir(".nicp-build-", "", parentDir(outputPath))
  defer:
    removeDir(workDir)
  let wasi = workDir / "wasi.wasm"
  let converted = workDir / "converted.wasm"
  let optimized = workDir / "optimized.wasm"
  let shrunk = workDir / "shrunk.wasm"
  let finalWasm = workDir / "final.wasm"

  let nimExe = absolutePath(nimPath)
  let optExe = absolutePath(wasmOptPath)
  let icExe = absolutePath(icWasmPath)
  let wasiExe = if skipWasi2ic: "" else: absolutePath(wasi2icPath)
  setCurrentDir(projectDir)
  defer:
    setCurrentDir(originalDir)

  var nimArgs = @[nimExe, "c"]
  if release:
    nimArgs.add("-d:release")
  nimArgs.add("-o:" & wasi)
  nimArgs.add(mainPath)
  result = runStage("Nim compile", nimArgs, wasi)
  if result != 0:
    return

  var input = wasi
  if skipWasi2ic:
    echo "wasi2ic: skipped (NICP_SKIP_WASI2IC=1)"
  else:
    result = runStage("wasi2ic", @[wasiExe, wasi, converted], converted)
    if result != 0:
      return
    input = converted

  result = runStage("wasm-opt", @[optExe, WasmOptFlags[wasmOpt], input,
    "-o", optimized], optimized)
  if result != 0:
    return
  result = runStage("ic-wasm shrink", @[icExe, optimized, "-o", shrunk,
    "shrink"], shrunk)
  if result != 0:
    return
  result = runStage("Candid metadata", @[icExe, shrunk, "-o", finalWasm,
    "metadata", "candid:service", "-f", candidPath, "-v", "public"], finalWasm)
  if result != 0:
    return

  moveFile(finalWasm, outputPath)
  echo "Build complete: ", outputPath, " (", getFileSize(outputPath),
    " bytes, ", (getMonoTime() - started).inMilliseconds, " ms)"
  return 0

proc compileWasm*(release: bool; wasmOpt: WasmOptLevel): int =
  try:
    return compileWasmImpl(release, wasmOpt)
  except CatchableError as e:
    stderr.writeLine("Build failed: " & e.msg)
    return 1
