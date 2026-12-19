# Cray-1 Vector Supercomputer Emulator Benchmark Entry Point
import cray_arch, programs

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

var gCpu: CrayCpu

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  initCrayCpu(gCpu)
  seedMemory(gCpu)

  runSaxpyBench(gCpu)
  runSparseCompressBench(gCpu)
  runGatherStencilBench(gCpu)
  runChainedReductionBench(gCpu)

  # Sanity invariant: functional-unit chaining MUST have occurred during vector workloads
  if gCpu.chainedIssues == 0'u64:
    wasmTrap()

  let hMem = XXH64(addr gCpu.mem[0], csize_t(sizeof(gCpu.mem)), 0xC1A90001'u64)
  let hV = XXH64(addr gCpu.v[0][0], csize_t(sizeof(gCpu.v)), hMem)
  let hS = XXH64(addr gCpu.s[0], csize_t(sizeof(gCpu.s)), hV)
  let hT = XXH64(addr gCpu.t[0], csize_t(sizeof(gCpu.t)), hS)
  let hA = XXH64(addr gCpu.a[0], csize_t(sizeof(gCpu.a)), hT)
  let hB = XXH64(addr gCpu.b[0], csize_t(sizeof(gCpu.b)), hA)

  let telemetry = gCpu.totalCycles xor (gCpu.chainedIssues shl 17) xor
                  (gCpu.bankConflicts shl 31) xor (gCpu.totalVecElements shl 7) xor
                  gCpu.vm xor uint64(gCpu.vl)
  return hB xor telemetry
