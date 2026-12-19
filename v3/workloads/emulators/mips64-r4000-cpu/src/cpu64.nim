# MIPS64 R4000 CPU Core (64-bit MIPS III ISA + Branch Delay Slot + LL/SC)
import jtlb

const
  RAM_SIZE* = 1024 * 1024 # 1 MiB physical RAM
  RAM_MASK* = uint64(RAM_SIZE - 1)

type
  Mips64Cpu* = object
    gpr*: array[32, uint64]
    hi*: uint64
    lo*: uint64
    pc*: uint64
    nextPc*: uint64
    inDelaySlot*: bool
    llBit*: bool
    llPa*: uint64
    cp0*: Cp0
    ram*: array[RAM_SIZE, uint8]
    halted*: bool

    # Telemetry
    insnCount*: uint64
    daddCount*: uint64
    dmultCount*: uint64
    ddivCount*: uint64
    llScSuccess*: uint64
    delaySlots*: uint64
    exceptions*: uint64
    erets*: uint64

proc initCpu*(cpu: var Mips64Cpu, entry: uint64) =
  for i in 0 ..< 32: cpu.gpr[i] = 0'u64
  cpu.hi = 0'u64
  cpu.lo = 0'u64
  cpu.pc = entry
  cpu.nextPc = entry + 4'u64
  cpu.inDelaySlot = false
  cpu.llBit = false
  cpu.llPa = 0'u64
  cpu.halted = false
  cpu.insnCount = 0'u64
  cpu.daddCount = 0'u64
  cpu.dmultCount = 0'u64
  cpu.ddivCount = 0'u64
  cpu.llScSuccess = 0'u64
  cpu.delaySlots = 0'u64
  cpu.exceptions = 0'u64
  cpu.erets = 0'u64
  initCp0(cpu.cp0)
  for i in 0 ..< RAM_SIZE: cpu.ram[i] = 0'u8

proc setGpr(cpu: var Mips64Cpu, r: int, v: uint64) {.inline.} =
  if r != 0:
    cpu.gpr[r and 31] = v

proc readPaU32*(cpu: Mips64Cpu, pa: uint64): uint32 {.inline.} =
  let a = int(pa and (RAM_MASK - 3'u64))
  uint32(cpu.ram[a]) or
  (uint32(cpu.ram[a + 1]) shl 8) or
  (uint32(cpu.ram[a + 2]) shl 16) or
  (uint32(cpu.ram[a + 3]) shl 24)

proc writePaU32*(cpu: var Mips64Cpu, pa: uint64, v: uint32) {.inline.} =
  let a = int(pa and (RAM_MASK - 3'u64))
  cpu.ram[a + 0] = uint8(v and 0xFF'u32)
  cpu.ram[a + 1] = uint8((v shr 8) and 0xFF'u32)
  cpu.ram[a + 2] = uint8((v shr 16) and 0xFF'u32)
  cpu.ram[a + 3] = uint8((v shr 24) and 0xFF'u32)

proc readPaU64*(cpu: Mips64Cpu, pa: uint64): uint64 {.inline.} =
  let lo = uint64(cpu.readPaU32(pa))
  let hi = uint64(cpu.readPaU32(pa + 4'u64))
  lo or (hi shl 32)

proc writePaU64*(cpu: var Mips64Cpu, pa: uint64, v: uint64) {.inline.} =
  cpu.writePaU32(pa, uint32(v and 0xFFFFFFFF'u64))
  cpu.writePaU32(pa + 4'u64, uint32(v shr 32))

proc sext16(v: uint32): uint64 {.inline.} =
  let s = cast[int16](uint16(v and 0xFFFF'u32))
  cast[uint64](int64(s))

proc sext32(v: uint32): uint64 {.inline.} =
  cast[uint64](int64(cast[int32](v)))

proc mul64u(a, b: uint64, hiOut: var uint64, loOut: var uint64) =
  let a0 = a and 0xFFFFFFFF'u64
  let a1 = a shr 32
  let b0 = b and 0xFFFFFFFF'u64
  let b1 = b shr 32
  let p00 = a0 * b0
  let p01 = a0 * b1
  let p10 = a1 * b0
  let p11 = a1 * b1
  let mid1 = (p00 shr 32) + (p01 and 0xFFFFFFFF'u64) + (p10 and 0xFFFFFFFF'u64)
  loOut = (p00 and 0xFFFFFFFF'u64) or ((mid1 and 0xFFFFFFFF'u64) shl 32)
  hiOut = p11 + (p01 shr 32) + (p10 shr 32) + (mid1 shr 32)

proc mul64s(a, b: int64, hiOut: var uint64, loOut: var uint64) =
  let neg = (a < 0) xor (b < 0)
  let ua = if a < 0: (not cast[uint64](a)) + 1'u64 else: cast[uint64](a)
  let ub = if b < 0: (not cast[uint64](b)) + 1'u64 else: cast[uint64](b)
  var hi, lo: uint64
  mul64u(ua, ub, hi, lo)
  if neg:
    lo = (not lo) + 1'u64
    let carry = if lo == 0'u64: 1'u64 else: 0'u64
    hi = (not hi) + carry
  hiOut = hi
  loOut = lo

proc raiseException(cpu: var Mips64Cpu, excCode: uint64, badVa: uint64) =
  cpu.exceptions += 1
  if (cpu.cp0.status and 2'u64) == 0'u64:
    if cpu.inDelaySlot:
      cpu.cp0.epc = cpu.pc - 4'u64
      cpu.cp0.cause = cpu.cp0.cause or 0x80000000'u64
    else:
      cpu.cp0.epc = cpu.pc
      cpu.cp0.cause = cpu.cp0.cause and not 0x80000000'u64
    cpu.cp0.status = cpu.cp0.status or 2'u64 # EXL = 1
  cpu.cp0.cause = (cpu.cp0.cause and not 0x7C'u64) or ((excCode and 0x1F'u64) shl 2)
  cpu.cp0.badVAddr = badVa
  cpu.cp0.entryHi = (badVa and not 0x1FFF'u64) or (cpu.cp0.entryHi and 0xFF'u64)
  cpu.cp0.context = (cpu.cp0.context and 0xFFFFFFFFFF800000'u64) or ((badVa shr 13) shl 4)
  cpu.inDelaySlot = false
  cpu.pc = 0xFFFFFFFF80000180'u64
  cpu.nextPc = cpu.pc + 4'u64

proc step*(cpu: var Mips64Cpu) =
  if cpu.halted: return
  cpu.cp0.count += 1
  let _ = nextRandom(cpu.cp0)

  var pcPa = 0'u64
  var exc = 0'u64
  if not translateVa(cpu.cp0, cpu.pc, false, pcPa, exc):
    cpu.raiseException(exc, cpu.pc)
    return

  let insn = cpu.readPaU32(pcPa)
  cpu.insnCount += 1

  let curPc = cpu.pc
  let delayPc = cpu.nextPc
  var nextSlotPc = delayPc + 4'u64
  var enterDelay = false

  if cpu.inDelaySlot:
    cpu.delaySlots += 1
    cpu.inDelaySlot = false

  let op = int((insn shr 26) and 0x3F'u32)
  let rs = int((insn shr 21) and 0x1F'u32)
  let rt = int((insn shr 16) and 0x1F'u32)
  let rd = int((insn shr 11) and 0x1F'u32)
  let sa = int((insn shr 6) and 0x1F'u32)
  let fn = int(insn and 0x3F'u32)
  let imm = uint32(insn and 0xFFFF'u32)
  let simm = sext16(imm)

  case op
  of 0x00: # SPECIAL
    case fn
    of 0x00: # SLL
      if insn != 0'u32:
        cpu.setGpr(rd, sext32(uint32(cpu.gpr[rt] and 0xFFFFFFFF'u64) shl sa))
    of 0x02: # SRL
      cpu.setGpr(rd, sext32(uint32(cpu.gpr[rt] and 0xFFFFFFFF'u64) shr sa))
    of 0x08: # JR
      nextSlotPc = cpu.gpr[rs]
      enterDelay = true
    of 0x09: # JALR
      let target = cpu.gpr[rs]
      cpu.setGpr(rd, curPc + 8'u64)
      nextSlotPc = target
      enterDelay = true
    of 0x0C: # SYSCALL
      cpu.raiseException(EXC_SYS, 0'u64)
      return
    of 0x0D: # BREAK (custom halt when code == 0x7FFF)
      if ((insn shr 6) and 0xFFFFF'u32) == 0x7FFF'u32:
        cpu.halted = true
        return
    of 0x10: cpu.setGpr(rd, cpu.hi) # MFHI
    of 0x11: cpu.hi = cpu.gpr[rs]   # MTHI
    of 0x12: cpu.setGpr(rd, cpu.lo) # MFLO
    of 0x13: cpu.lo = cpu.gpr[rs]   # MTLO
    of 0x14: # DSLLV
      cpu.setGpr(rd, cpu.gpr[rt] shl int(cpu.gpr[rs] and 63'u64))
    of 0x16: # DSRLV
      cpu.setGpr(rd, cpu.gpr[rt] shr int(cpu.gpr[rs] and 63'u64))
    of 0x17: # DSRAV
      cpu.setGpr(rd, cast[uint64](cast[int64](cpu.gpr[rt]) shr int(cpu.gpr[rs] and 63'u64)))
    of 0x1C: # DMULT
      cpu.dmultCount += 1
      mul64s(cast[int64](cpu.gpr[rs]), cast[int64](cpu.gpr[rt]), cpu.hi, cpu.lo)
    of 0x1D: # DMULTU
      cpu.dmultCount += 1
      mul64u(cpu.gpr[rs], cpu.gpr[rt], cpu.hi, cpu.lo)
    of 0x1E: # DDIV
      cpu.ddivCount += 1
      let a = cast[int64](cpu.gpr[rs])
      let b = cast[int64](cpu.gpr[rt])
      if b != 0:
        cpu.lo = cast[uint64](a div b)
        cpu.hi = cast[uint64](a mod b)
    of 0x1F: # DDIVU
      cpu.ddivCount += 1
      let a = cpu.gpr[rs]
      let b = cpu.gpr[rt]
      if b != 0'u64:
        cpu.lo = a div b
        cpu.hi = a mod b
    of 0x20, 0x21: # ADD / ADDU
      cpu.setGpr(rd, sext32(uint32((cpu.gpr[rs] + cpu.gpr[rt]) and 0xFFFFFFFF'u64)))
    of 0x22, 0x23: # SUB / SUBU
      cpu.setGpr(rd, sext32(uint32((cpu.gpr[rs] - cpu.gpr[rt]) and 0xFFFFFFFF'u64)))
    of 0x24: cpu.setGpr(rd, cpu.gpr[rs] and cpu.gpr[rt]) # AND
    of 0x25: cpu.setGpr(rd, cpu.gpr[rs] or cpu.gpr[rt])  # OR
    of 0x26: cpu.setGpr(rd, cpu.gpr[rs] xor cpu.gpr[rt]) # XOR
    of 0x27: cpu.setGpr(rd, not (cpu.gpr[rs] or cpu.gpr[rt])) # NOR
    of 0x2A: # SLT
      cpu.setGpr(rd, if cast[int64](cpu.gpr[rs]) < cast[int64](cpu.gpr[rt]): 1'u64 else: 0'u64)
    of 0x2B: # SLTU
      cpu.setGpr(rd, if cpu.gpr[rs] < cpu.gpr[rt]: 1'u64 else: 0'u64)
    of 0x2C, 0x2D: # DADD / DADDU
      cpu.daddCount += 1
      cpu.setGpr(rd, cpu.gpr[rs] + cpu.gpr[rt])
    of 0x2E, 0x2F: # DSUB / DSUBU
      cpu.daddCount += 1
      cpu.setGpr(rd, cpu.gpr[rs] - cpu.gpr[rt])
    of 0x38: cpu.setGpr(rd, cpu.gpr[rt] shl sa) # DSLL
    of 0x3A: cpu.setGpr(rd, cpu.gpr[rt] shr sa) # DSRL
    of 0x3B: cpu.setGpr(rd, cast[uint64](cast[int64](cpu.gpr[rt]) shr sa)) # DSRA
    of 0x3C: cpu.setGpr(rd, cpu.gpr[rt] shl (sa + 32)) # DSLL32
    of 0x3E: cpu.setGpr(rd, cpu.gpr[rt] shr (sa + 32)) # DSRL32
    of 0x3F: cpu.setGpr(rd, cast[uint64](cast[int64](cpu.gpr[rt]) shr (sa + 32))) # DSRA32
    else: discard

  of 0x02: # J
    let target = (delayPc and 0xFFFFFFFFF0000000'u64) or (uint64(insn and 0x03FFFFFF'u32) shl 2)
    nextSlotPc = target
    enterDelay = true
  of 0x03: # JAL
    let target = (delayPc and 0xFFFFFFFFF0000000'u64) or (uint64(insn and 0x03FFFFFF'u32) shl 2)
    cpu.setGpr(31, curPc + 8'u64)
    nextSlotPc = target
    enterDelay = true
  of 0x04: # BEQ
    if cpu.gpr[rs] == cpu.gpr[rt]:
      nextSlotPc = delayPc + (simm shl 2)
      enterDelay = true
  of 0x05: # BNE
    if cpu.gpr[rs] != cpu.gpr[rt]:
      nextSlotPc = delayPc + (simm shl 2)
      enterDelay = true
  of 0x06: # BLEZ
    if cast[int64](cpu.gpr[rs]) <= 0:
      nextSlotPc = delayPc + (simm shl 2)
      enterDelay = true
  of 0x07: # BGTZ
    if cast[int64](cpu.gpr[rs]) > 0:
      nextSlotPc = delayPc + (simm shl 2)
      enterDelay = true

  of 0x08, 0x09: # ADDI / ADDIU
    cpu.setGpr(rt, sext32(uint32((cpu.gpr[rs] + simm) and 0xFFFFFFFF'u64)))
  of 0x0A: # SLTI
    cpu.setGpr(rt, if cast[int64](cpu.gpr[rs]) < cast[int64](simm): 1'u64 else: 0'u64)
  of 0x0B: # SLTIU
    cpu.setGpr(rt, if cpu.gpr[rs] < simm: 1'u64 else: 0'u64)
  of 0x0C: cpu.setGpr(rt, cpu.gpr[rs] and uint64(imm)) # ANDI
  of 0x0D: cpu.setGpr(rt, cpu.gpr[rs] or uint64(imm))  # ORI
  of 0x0E: cpu.setGpr(rt, cpu.gpr[rs] xor uint64(imm)) # XORI
  of 0x0F: cpu.setGpr(rt, sext32(imm shl 16))          # LUI

  of 0x10: # COP0
    if rs == 0x00: # MFC0
      cpu.setGpr(rt, sext32(uint32(readCp0(cpu.cp0, rd) and 0xFFFFFFFF'u64)))
    elif rs == 0x01: # DMFC0
      cpu.setGpr(rt, readCp0(cpu.cp0, rd))
    elif rs == 0x04: # MTC0
      writeCp0(cpu.cp0, rd, sext32(uint32(cpu.gpr[rt] and 0xFFFFFFFF'u64)))
    elif rs == 0x05: # DMTC0
      writeCp0(cpu.cp0, rd, cpu.gpr[rt])
    elif rs >= 0x10: # CO
      case fn
      of 0x01: tlbr(cpu.cp0) # TLBR
      of 0x02: writeTlbAt(cpu.cp0, int(cpu.cp0.index)) # TLBWI
      of 0x06: writeTlbAt(cpu.cp0, int(cpu.cp0.random)) # TLBWR
      of 0x08: tlbp(cpu.cp0) # TLBP
      of 0x18: # ERET
        cpu.erets += 1
        cpu.cp0.status = cpu.cp0.status and not 2'u64 # clear EXL
        cpu.llBit = false
        cpu.inDelaySlot = false
        cpu.pc = cpu.cp0.epc
        cpu.nextPc = cpu.pc + 4'u64
        return
      else: discard

  of 0x18, 0x19: # DADDI / DADDIU
    cpu.daddCount += 1
    cpu.setGpr(rt, cpu.gpr[rs] + simm)

  of 0x23: # LW
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, false, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.setGpr(rt, sext32(cpu.readPaU32(pa)))
  of 0x27: # LWU
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, false, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.setGpr(rt, uint64(cpu.readPaU32(pa)))
  of 0x2B: # SW
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, true, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.writePaU32(pa, uint32(cpu.gpr[rt] and 0xFFFFFFFF'u64))

  of 0x30: # LL (32-bit Load Linked)
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, false, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.llBit = true
    cpu.llPa = pa
    cpu.cp0.llAddr = pa shr 4
    cpu.setGpr(rt, sext32(cpu.readPaU32(pa)))
  of 0x34: # LLD (64-bit Load Linked)
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, false, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.llBit = true
    cpu.llPa = pa
    cpu.cp0.llAddr = pa shr 4
    cpu.setGpr(rt, cpu.readPaU64(pa))

  of 0x37: # LD
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, false, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.setGpr(rt, cpu.readPaU64(pa))

  of 0x38: # SC (32-bit Store Conditional)
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, true, pa, exc):
      cpu.raiseException(exc, va)
      return
    if cpu.llBit and pa == cpu.llPa:
      cpu.writePaU32(pa, uint32(cpu.gpr[rt] and 0xFFFFFFFF'u64))
      cpu.setGpr(rt, 1'u64)
      cpu.llScSuccess += 1
    else:
      cpu.setGpr(rt, 0'u64)
    cpu.llBit = false

  of 0x3C: # SCD (64-bit Store Conditional)
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, true, pa, exc):
      cpu.raiseException(exc, va)
      return
    if cpu.llBit and pa == cpu.llPa:
      cpu.writePaU64(pa, cpu.gpr[rt])
      cpu.setGpr(rt, 1'u64)
      cpu.llScSuccess += 1
    else:
      cpu.setGpr(rt, 0'u64)
    cpu.llBit = false

  of 0x3F: # SD
    let va = cpu.gpr[rs] + simm
    var pa = 0'u64
    if not translateVa(cpu.cp0, va, true, pa, exc):
      cpu.raiseException(exc, va)
      return
    cpu.writePaU64(pa, cpu.gpr[rt])

  else: discard

  cpu.pc = delayPc
  cpu.nextPc = nextSlotPc
  if enterDelay:
    cpu.inDelaySlot = true
