import f8_romc

const
  FLAG_S* = 0x01'u8   # Sign (1 when MSB=0 in F8! Note: in F8 S = !(result & 0x80))
  FLAG_C* = 0x02'u8   # Carry
  FLAG_Z* = 0x04'u8   # Zero
  FLAG_O* = 0x08'u8   # Overflow
  FLAG_ICB* = 0x10'u8 # Interrupt Control Bit

type
  F8Cpu* = object
    a*: uint8
    w*: uint8
    isar*: uint8
    scratch*: array[64, uint8]
    pc0*: uint16
    pc1*: uint16
    dc0*: uint16
    dc1*: uint16
    rom*: array[4096, uint8]
    ram*: array[2048, uint8]
    ports*: array[16, uint8]
    cycles*: uint64
    romcHash*: uint64
    halted*: bool

proc emitRomc(cpu: var F8Cpu, state: RomcState, busVal: uint8) {.inline.} =
  cpu.cycles += romcCycles(state)
  cpu.romcHash = (cpu.romcHash xor ((uint64(ord(state)) shl 8) or uint64(busVal))) * 1099511628211'u64

proc reset*(cpu: var F8Cpu) =
  cpu.a = 0
  cpu.w = 0
  cpu.isar = 0
  for i in 0..63:
    cpu.scratch[i] = 0
  cpu.pc0 = 0
  cpu.pc1 = 0
  cpu.dc0 = 0
  cpu.dc1 = 0
  for i in 0..4095:
    cpu.rom[i] = 0x2B # NOP
  for i in 0..2047:
    cpu.ram[i] = uint8((i * 17 + 0x33) and 0xFF)
  for i in 0..15:
    cpu.ports[i] = 0
  cpu.cycles = 0
  cpu.romcHash = 14695981039346656037'u64
  cpu.halted = false

proc readMem*(cpu: F8Cpu, addr16: uint16): uint8 {.inline.} =
  if addr16 < 0x1000'u16:
    result = cpu.rom[int(addr16)]
  elif addr16 >= 0x2000'u16 and addr16 < 0x2800'u16:
    result = cpu.ram[int(addr16 - 0x2000'u16)]
  else:
    result = 0xFF'u8

proc writeMem*(cpu: var F8Cpu, addr16: uint16, val: uint8) {.inline.} =
  if addr16 >= 0x2000'u16 and addr16 < 0x2800'u16:
    cpu.ram[int(addr16 - 0x2000'u16)] = val

proc fetchPc0*(cpu: var F8Cpu, state: RomcState): uint8 {.inline.} =
  let v = cpu.readMem(cpu.pc0)
  cpu.pc0 = cpu.pc0 + 1'u16
  cpu.emitRomc(state, v)
  result = v

proc readDc0*(cpu: var F8Cpu): uint8 {.inline.} =
  let v = cpu.readMem(cpu.dc0)
  cpu.dc0 = cpu.dc0 + 1'u16
  cpu.emitRomc(rcReadDc0Inc, v)
  result = v

proc writeDc0*(cpu: var F8Cpu, val: uint8) {.inline.} =
  cpu.writeMem(cpu.dc0, val)
  cpu.dc0 = cpu.dc0 + 1'u16
  cpu.emitRomc(rcWriteDc0Inc, val)

proc getScratchAddr*(cpu: var F8Cpu, r: uint8): int {.inline.} =
  let reg = r and 0x0F'u8
  if reg < 12'u8:
    return int(reg)
  let cur = int(cpu.isar and 0x3F'u8)
  if reg == 12'u8: # IS
    return cur
  elif reg == 13'u8: # IS+ (wraps lower 3 bits only)
    let hi = cpu.isar and 0x38'u8
    let lo = (cpu.isar + 1'u8) and 0x07'u8
    cpu.isar = hi or lo
    return cur
  elif reg == 14'u8: # IS- (wraps lower 3 bits only)
    let hi = cpu.isar and 0x38'u8
    let lo = (cpu.isar - 1'u8) and 0x07'u8
    cpu.isar = hi or lo
    return cur
  return cur

proc setFlagsLogic*(cpu: var F8Cpu, res: uint8) {.inline.} =
  var f = cpu.w and FLAG_ICB
  if res == 0'u8: f = f or FLAG_Z
  if (res and 0x80'u8) == 0'u8: f = f or FLAG_S
  cpu.w = f

proc add8*(cpu: var F8Cpu, x: uint8, y: uint8): uint8 {.inline.} =
  let sum16 = uint16(x) + uint16(y)
  let res = uint8(sum16 and 0xFF'u16)
  var f = cpu.w and FLAG_ICB
  if res == 0'u8: f = f or FLAG_Z
  if (res and 0x80'u8) == 0'u8: f = f or FLAG_S
  if sum16 > 0xFF'u16: f = f or FLAG_C
  if ((not (x xor y)) and (x xor res) and 0x80'u8) != 0'u8: f = f or FLAG_O
  cpu.w = f
  result = res

proc bcdAdd8*(cpu: var F8Cpu, x: uint8, y: uint8): uint8 {.inline.} =
  # F8 ASD/AMD BCD addition assuming excess-6 bias in one operand or standard BCD adjust
  var lo = (x and 0x0F'u8) + (y and 0x0F'u8)
  var carry = 0'u16
  if lo > 9'u8:
    lo = (lo + 6'u8) and 0x0F'u8
    carry = 0x10'u16
  var hi = uint16(x and 0xF0'u8) + uint16(y and 0xF0'u8) + carry
  var cFlag = false
  if hi > 0x90'u16:
    hi = hi + 0x60'u16
    cFlag = true
  let res = uint8((hi and 0xF0'u16) or uint16(lo))
  var f = cpu.w and FLAG_ICB
  if res == 0'u8: f = f or FLAG_Z
  if (res and 0x80'u8) == 0'u8: f = f or FLAG_S
  if cFlag: f = f or FLAG_C
  cpu.w = f
  result = res

proc branchRel*(cpu: var F8Cpu, disp: uint8) {.inline.} =
  let signedDisp = cast[int8](disp)
  let base = int32(cpu.pc0) - 1
  cpu.pc0 = uint16((base + int32(signedDisp)) and 0xFFFF)
  cpu.emitRomc(rcFetchLong, disp)

proc step*(cpu: var F8Cpu) =
  if cpu.halted:
    return
  let op = cpu.fetchPc0(rcFetchIncPc0)
  case op
  of 0x00'u8: cpu.a = cpu.scratch[12] # LR A, KU
  of 0x01'u8: cpu.a = cpu.scratch[13] # LR A, KL
  of 0x02'u8: cpu.a = cpu.scratch[14] # LR A, QU
  of 0x03'u8: cpu.a = cpu.scratch[15] # LR A, QL
  of 0x04'u8: cpu.scratch[12] = cpu.a # LR KU, A
  of 0x05'u8: cpu.scratch[13] = cpu.a # LR KL, A
  of 0x06'u8: cpu.scratch[14] = cpu.a # LR QU, A
  of 0x07'u8: cpu.scratch[15] = cpu.a # LR QL, A
  of 0x08'u8: # LR K, P
    cpu.scratch[12] = uint8((cpu.pc1 shr 8) and 0xFF'u16)
    cpu.scratch[13] = uint8(cpu.pc1 and 0xFF'u16)
    cpu.emitRomc(rcSavePc0ToK, cpu.scratch[12])
  of 0x09'u8: # LR P, K
    cpu.pc1 = (uint16(cpu.scratch[12]) shl 8) or uint16(cpu.scratch[13])
    cpu.emitRomc(rcCopyQToPc1, cpu.scratch[13])
  of 0x0A'u8: cpu.a = cpu.isar        # LR A, IS
  of 0x0B'u8: cpu.isar = cpu.a and 0x3F'u8 # LR IS, A
  of 0x0C'u8: # PK
    cpu.pc1 = cpu.pc0
    cpu.pc0 = (uint16(cpu.scratch[12]) shl 8) or uint16(cpu.scratch[13])
    cpu.emitRomc(rcCopyPc0ToPc1, 0)
  of 0x0D'u8: # LR P0, Q
    cpu.pc0 = (uint16(cpu.scratch[14]) shl 8) or uint16(cpu.scratch[15])
    cpu.emitRomc(rcLoadPc0, 0)
  of 0x0E'u8: # LR Q, DC
    cpu.scratch[14] = uint8((cpu.dc0 shr 8) and 0xFF'u16)
    cpu.scratch[15] = uint8(cpu.dc0 and 0xFF'u16)
    cpu.emitRomc(rcCopyDc0ToH, cpu.scratch[14])
  of 0x0F'u8: # LR DC, Q
    cpu.dc0 = (uint16(cpu.scratch[14]) shl 8) or uint16(cpu.scratch[15])
    cpu.emitRomc(rcCopyHToDc0, cpu.scratch[15])
  of 0x10'u8: # LR DC, H
    cpu.dc0 = (uint16(cpu.scratch[10]) shl 8) or uint16(cpu.scratch[11])
    cpu.emitRomc(rcCopyHToDc0, cpu.scratch[10])
  of 0x11'u8: # LR H, DC
    cpu.scratch[10] = uint8((cpu.dc0 shr 8) and 0xFF'u16)
    cpu.scratch[11] = uint8(cpu.dc0 and 0xFF'u16)
    cpu.emitRomc(rcCopyDc0ToH, cpu.scratch[11])
  of 0x12'u8: # SR 1
    cpu.a = cpu.a shr 1
    cpu.setFlagsLogic(cpu.a)
  of 0x13'u8: # SL 1
    cpu.a = cpu.a shl 1
    cpu.setFlagsLogic(cpu.a)
  of 0x14'u8: # SR 4
    cpu.a = cpu.a shr 4
    cpu.setFlagsLogic(cpu.a)
  of 0x15'u8: # SL 4
    cpu.a = cpu.a shl 4
    cpu.setFlagsLogic(cpu.a)
  of 0x16'u8: # LM
    cpu.a = cpu.readDc0()
  of 0x17'u8: # ST
    cpu.writeDc0(cpu.a)
  of 0x18'u8: # COM
    cpu.a = not cpu.a
    cpu.setFlagsLogic(cpu.a)
  of 0x19'u8: # LNK
    let c = if (cpu.w and FLAG_C) != 0'u8: 1'u8 else: 0'u8
    cpu.a = cpu.add8(cpu.a, c)
  of 0x1A'u8: # DI
    cpu.w = cpu.w and (not FLAG_ICB)
  of 0x1B'u8: # EI
    cpu.w = cpu.w or FLAG_ICB
  of 0x1C'u8: # POP
    cpu.pc0 = cpu.pc1
    cpu.emitRomc(rcCopyPc1ToPc0, 0)
  of 0x1D'u8: # LR W, J
    cpu.w = cpu.scratch[9] and 0x1F'u8
  of 0x1E'u8: # LR J, W
    cpu.scratch[9] = cpu.w and 0x1F'u8
  of 0x1F'u8: # INC
    cpu.a = cpu.add8(cpu.a, 1'u8)
  of 0x20'u8: # LI
    cpu.a = cpu.fetchPc0(rcFetchImm)
  of 0x21'u8: # NI
    let imm = cpu.fetchPc0(rcFetchImm)
    cpu.a = cpu.a and imm
    cpu.setFlagsLogic(cpu.a)
  of 0x22'u8: # OI
    let imm = cpu.fetchPc0(rcFetchImm)
    cpu.a = cpu.a or imm
    cpu.setFlagsLogic(cpu.a)
  of 0x23'u8: # XI
    let imm = cpu.fetchPc0(rcFetchImm)
    cpu.a = cpu.a xor imm
    cpu.setFlagsLogic(cpu.a)
  of 0x24'u8: # AI
    let imm = cpu.fetchPc0(rcFetchImm)
    cpu.a = cpu.add8(cpu.a, imm)
  of 0x25'u8: # CI
    let imm = cpu.fetchPc0(rcFetchImm)
    discard cpu.add8(imm, (not cpu.a) + 1'u8)
  of 0x26'u8: # IN port
    let port = cpu.fetchPc0(rcFetchImm) and 0x0F'u8
    cpu.a = cpu.ports[int(port)]
    cpu.setFlagsLogic(cpu.a)
  of 0x27'u8: # OUT port
    let port = cpu.fetchPc0(rcFetchImm) and 0x0F'u8
    cpu.ports[int(port)] = cpu.a
  of 0x28'u8: # PI
    let hi = cpu.fetchPc0(rcFetchImm)
    let lo = cpu.fetchPc0(rcFetchImm)
    cpu.pc1 = cpu.pc0
    cpu.pc0 = (uint16(hi) shl 8) or uint16(lo)
    cpu.emitRomc(rcCopyPc0ToPc1, hi)
    cpu.emitRomc(rcLoadPc0, lo)
  of 0x29'u8: # JMP
    let hi = cpu.fetchPc0(rcFetchImm)
    let lo = cpu.fetchPc0(rcFetchImm)
    cpu.pc0 = (uint16(hi) shl 8) or uint16(lo)
    cpu.emitRomc(rcLoadPc0, lo)
  of 0x2A'u8: # DCI
    let hi = cpu.fetchPc0(rcFetchImm)
    let lo = cpu.fetchPc0(rcFetchImm)
    cpu.dc0 = (uint16(hi) shl 8) or uint16(lo)
    cpu.emitRomc(rcLoadDc0, lo)
  of 0x2B'u8: # NOP
    cpu.emitRomc(rcIdle, 0)
  of 0x2C'u8: # XDC
    let tmp = cpu.dc0
    cpu.dc0 = cpu.dc1
    cpu.dc1 = tmp
    cpu.emitRomc(rcIdle, 0)
  of 0x2D'u8, 0x2E'u8: # Unimplemented opcodes -> idle
    cpu.emitRomc(rcIdle, op)
  of 0x2F'u8: # Custom halt sentinel for test ROM termination
    cpu.halted = true
  of 0x30'u8..0x3F'u8: # DS r
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.scratch[idx] = cpu.add8(cpu.scratch[idx], 0xFF'u8)
  of 0x40'u8..0x4F'u8: # LR A, r
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.a = cpu.scratch[idx]
  of 0x50'u8..0x5F'u8: # LR r, A
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.scratch[idx] = cpu.a
  of 0x60'u8..0x67'u8: # LISU e
    cpu.isar = (cpu.isar and 0x07'u8) or ((op and 0x07'u8) shl 3)
  of 0x68'u8..0x6F'u8: # LISL e
    cpu.isar = (cpu.isar and 0x38'u8) or (op and 0x07'u8)
  of 0x70'u8..0x7F'u8: # LIS n
    cpu.a = op and 0x0F'u8
  of 0x80'u8..0x87'u8: # BT t, disp
    let disp = cpu.fetchPc0(rcFetchImm)
    if (cpu.w and (op and 0x07'u8)) != 0'u8:
      cpu.branchRel(disp)
  of 0x88'u8: # AM
    let m = cpu.readDc0()
    cpu.a = cpu.add8(cpu.a, m)
  of 0x89'u8: # AMD
    let m = cpu.readDc0()
    cpu.a = cpu.bcdAdd8(cpu.a, m)
  of 0x8A'u8: # NM
    cpu.a = cpu.a and cpu.readDc0()
    cpu.setFlagsLogic(cpu.a)
  of 0x8B'u8: # OM
    cpu.a = cpu.a or cpu.readDc0()
    cpu.setFlagsLogic(cpu.a)
  of 0x8C'u8: # XM
    cpu.a = cpu.a xor cpu.readDc0()
    cpu.setFlagsLogic(cpu.a)
  of 0x8D'u8: # CM
    let m = cpu.readDc0()
    discard cpu.add8(m, (not cpu.a) + 1'u8)
  of 0x8E'u8: # ADC
    let s = cast[int8](cpu.a)
    cpu.dc0 = uint16((int32(cpu.dc0) + int32(s)) and 0xFFFF)
    cpu.emitRomc(rcAddAccToDc0, cpu.a)
  of 0x8F'u8: # BR7
    let disp = cpu.fetchPc0(rcFetchImm)
    if (cpu.isar and 0x07'u8) != 0x07'u8:
      cpu.branchRel(disp)
  of 0x90'u8..0x9F'u8: # BF t, disp
    let disp = cpu.fetchPc0(rcFetchImm)
    let mask = op and 0x0F'u8
    if (cpu.w and mask) == 0'u8:
      cpu.branchRel(disp)
  of 0xA0'u8..0xAF'u8: # INS
    let p = int(op and 0x0F'u8)
    cpu.a = cpu.ports[p]
    cpu.setFlagsLogic(cpu.a)
  of 0xB0'u8..0xBF'u8: # OUTS
    let p = int(op and 0x0F'u8)
    cpu.ports[p] = cpu.a
  of 0xC0'u8..0xCF'u8: # AS r
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.a = cpu.add8(cpu.a, cpu.scratch[idx])
  of 0xD0'u8..0xDF'u8: # ASD r
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.a = cpu.bcdAdd8(cpu.a, cpu.scratch[idx])
  of 0xE0'u8..0xEF'u8: # XS r
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.a = cpu.a xor cpu.scratch[idx]
    cpu.setFlagsLogic(cpu.a)
  of 0xF0'u8..0xFF'u8: # NS r
    let idx = cpu.getScratchAddr(op and 0x0F'u8)
    cpu.a = cpu.a and cpu.scratch[idx]
    cpu.setFlagsLogic(cpu.a)
