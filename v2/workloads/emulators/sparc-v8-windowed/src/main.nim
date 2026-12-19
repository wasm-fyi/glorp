import regwin, cpu, programs

var gCpu: SparcCpu

proc mix64(h: uint64, x: uint64): uint64 {.inline.} =
  var v = h xor x
  v *= 0x100000001b3'u64
  v = v xor (v shr 33)
  v *= 0xff51afd7ed558ccd'u64
  v = v xor (v shr 33)
  v

proc hashCpu(cpu: SparcCpu, h0: uint64): uint64 =
  var h = h0
  h = mix64(h, cpu.cycles)
  h = mix64(h, (uint64(cpu.rf.winOverflowCount) shl 32) or uint64(cpu.rf.winUnderflowCount))
  h = mix64(h, (uint64(cpu.rf.tagOverflowCount) shl 32) or uint64(cpu.trapCount))
  h = mix64(h, uint64(cpu.rf.psr))
  h = mix64(h, uint64(cpu.rf.wim))
  h = mix64(h, uint64(cpu.rf.y))
  for i in 0..<PHYS_REGS:
    h = mix64(h, uint64(cpu.rf.phys[i]))
  # Fold active RAM region
  for i in countup(0, RAM_SIZE - 4, 4):
    let w = (uint32(cpu.ram[i]) shl 24) or (uint32(cpu.ram[i+1]) shl 16) or
            (uint32(cpu.ram[i+2]) shl 8) or uint32(cpu.ram[i+3])
    if w != 0'u32:
      h = mix64(h, (uint64(i) shl 32) or uint64(w))
  h

proc benchmark*(): uint64 {.exportc.} =
  var h = 0xcbf29ce484222325'u64

  # Workload 1: Recursive fib(12) forcing circular 8-window overflow & underflow traps
  loadRecursiveWindowProgram(gCpu)
  gCpu.run(200000'u32)
  if not gCpu.halted:
    return 0xDEAD0001'u64
  if gCpu.rf.readReg(1'u32) != 144'u32: # fib(12) == 144
    return 0xDEAD0002'u64
  if gCpu.rf.winOverflowCount == 0'u32 or gCpu.rf.winUnderflowCount == 0'u32:
    return 0xDEAD0003'u64
  h = hashCpu(gCpu, h)

  # Workload 2: Tagged TADDcc / TADDccTV traps + 64-bit SMUL + big-endian memory
  loadTaggedAndMulProgram(gCpu)
  gCpu.run(50000'u32)
  if not gCpu.halted:
    return 0xDEAD0004'u64
  if gCpu.rf.tagOverflowCount == 0'u32 or gCpu.rf.readReg(5'u32) != gCpu.rf.tagOverflowCount:
    return 0xDEAD0005'u64
  h = hashCpu(gCpu, h)

  h
