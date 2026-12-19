import jtlb, cpu64, guest_os

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc r4k_mdmx_mix_simd(buf: ptr uint8, seed: uint64): uint64 {.importc, cdecl.}
proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

var gCpu: Mips64Cpu

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  initCpu(gCpu, VA_BOOT)
  loadGuestSystem(gCpu)

  var steps = 0
  while not gCpu.halted and steps < 100_000:
    step(gCpu)
    steps += 1

  # Verify MIPS64 R4000 invariants
  if not gCpu.halted or
     gCpu.daddCount < 200 or
     gCpu.dmultCount < 100 or
     gCpu.ddivCount < 50 or
     gCpu.llScSuccess < 100 or
     gCpu.delaySlots < 150 or
     gCpu.cp0.tlbMisses < 48 or
     gCpu.cp0.tlbWrites < 48 or
     gCpu.cp0.tlbHits < 200 or
     gCpu.cp0.simdProbes < 200 or
     gCpu.erets < 50:
    wasmTrap()

  # Run Relaxed-SIMD MDMX mix pass across modified guest pages
  var mdmx = 0x123456789ABCDEF0'u64
  for p in 0 ..< 16:
    let off = 0x20000 + p * 4096
    mdmx = r4k_mdmx_mix_simd(addr gCpu.ram[off], mdmx)

  var h = XXH64(addr gCpu.gpr[0], csize_t(sizeof(gCpu.gpr)), mdmx)
  h = XXH64(addr gCpu.ram[0x20000], csize_t(65536), h)
  var stats = [
    gCpu.insnCount,
    gCpu.daddCount,
    gCpu.dmultCount,
    gCpu.ddivCount,
    gCpu.llScSuccess,
    gCpu.cp0.tlbHits,
    gCpu.cp0.tlbMisses,
    gCpu.erets
  ]
  XXH64(addr stats[0], csize_t(sizeof(stats)), h)
