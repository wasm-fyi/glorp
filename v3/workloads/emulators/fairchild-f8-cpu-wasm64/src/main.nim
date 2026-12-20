import f8_cpu
import programs

proc glorp_heap_reset() {.importc: "glorp_heap_reset", cdecl.}

var gCpu: F8Cpu

proc fnvMix(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  gCpu.reset()
  gCpu.loadTestRom()

  var steps = 0
  while not gCpu.halted and steps < 2000:
    gCpu.step()
    steps += 1

  var h = gCpu.romcHash
  h = fnvMix(h, gCpu.cycles)
  h = fnvMix(h, uint64(gCpu.a))
  h = fnvMix(h, uint64(gCpu.w))
  h = fnvMix(h, uint64(gCpu.isar))
  h = fnvMix(h, uint64(gCpu.pc0))
  h = fnvMix(h, uint64(gCpu.dc0))
  h = fnvMix(h, uint64(gCpu.dc1))

  for i in 0..63:
    h = fnvMix(h, uint64(gCpu.scratch[i]))
  for i in 0..31:
    h = fnvMix(h, uint64(gCpu.ram[i]))
  for i in 0..15:
    h = fnvMix(h, uint64(gCpu.ports[i]))

  result = h
