import regwin, alu

const
  RAM_SIZE* = 65536
  RAM_MASK* = RAM_SIZE - 1

type
  SparcCpu* = object
    ram*: array[RAM_SIZE, uint8]
    rf*: RegFile
    pc*: uint32
    npc*: uint32
    halted*: bool
    cycles*: uint64
    trapCount*: uint32

proc reset*(cpu: var SparcCpu, entryPc: uint32) =
  zeroMem(addr cpu.ram[0], RAM_SIZE)
  cpu.rf.reset()
  cpu.pc = entryPc
  cpu.npc = entryPc + 4'u32
  cpu.halted = false
  cpu.cycles = 0'u64
  cpu.trapCount = 0'u32

# Big-endian SPARC v8 memory loads/stores
proc load8*(cpu: SparcCpu, addr0: uint32): uint8 {.inline.} =
  cpu.ram[addr0 and uint32(RAM_MASK)]

proc load16*(cpu: SparcCpu, addr0: uint32): uint16 {.inline.} =
  let a = addr0 and uint32(RAM_MASK)
  (uint16(cpu.ram[a]) shl 8) or uint16(cpu.ram[(a + 1'u32) and uint32(RAM_MASK)])

proc load32*(cpu: SparcCpu, addr0: uint32): uint32 {.inline.} =
  let a = addr0 and uint32(RAM_MASK)
  (uint32(cpu.ram[a]) shl 24) or
  (uint32(cpu.ram[(a + 1'u32) and uint32(RAM_MASK)]) shl 16) or
  (uint32(cpu.ram[(a + 2'u32) and uint32(RAM_MASK)]) shl 8) or
   uint32(cpu.ram[(a + 3'u32) and uint32(RAM_MASK)])

proc store8*(cpu: var SparcCpu, addr0: uint32, v: uint8) {.inline.} =
  cpu.ram[addr0 and uint32(RAM_MASK)] = v

proc store16*(cpu: var SparcCpu, addr0: uint32, v: uint16) {.inline.} =
  let a = addr0 and uint32(RAM_MASK)
  cpu.ram[a] = uint8((v shr 8) and 0xFF'u16)
  cpu.ram[(a + 1'u32) and uint32(RAM_MASK)] = uint8(v and 0xFF'u16)

proc store32*(cpu: var SparcCpu, addr0: uint32, v: uint32) {.inline.} =
  let a = addr0 and uint32(RAM_MASK)
  cpu.ram[a] = uint8((v shr 24) and 0xFF'u32)
  cpu.ram[(a + 1'u32) and uint32(RAM_MASK)] = uint8((v shr 16) and 0xFF'u32)
  cpu.ram[(a + 2'u32) and uint32(RAM_MASK)] = uint8((v shr 8) and 0xFF'u32)
  cpu.ram[(a + 3'u32) and uint32(RAM_MASK)] = uint8(v and 0xFF'u32)

proc raiseTrap*(cpu: var SparcCpu, tt: uint32) =
  cpu.trapCount += 1'u32
  if tt == TT_WINDOW_OVERFLOW: cpu.rf.winOverflowCount += 1'u32
  elif tt == TT_WINDOW_UNDERFLOW: cpu.rf.winUnderflowCount += 1'u32
  elif tt == TT_TAG_OVERFLOW: cpu.rf.tagOverflowCount += 1'u32

  # SPARC v8 trap entry:
  # 1) Disable traps (ET=0), PS <- S, S <- 1, CWP <- (CWP - 1) mod 8
  let oldS = if (cpu.rf.psr and PSR_S) != 0'u32: PSR_PS else: 0'u32
  let newCwp = (cpu.rf.cwp() - 1'u32) and 7'u32
  cpu.rf.psr = (cpu.rf.psr and not (PSR_ET or PSR_PS or PSR_CWP_MASK)) or oldS or PSR_S or newCwp

  # 2) Save PC -> %l1 (r17), nPC -> %l2 (r18) in the new trap window
  cpu.rf.writeReg(17'u32, cpu.pc)
  cpu.rf.writeReg(18'u32, cpu.npc)

  # 3) Update TBR.tt and jump to TBR
  cpu.rf.tbr = (cpu.rf.tbr and 0xFFFFF000'u32) or ((tt and 0xFF'u32) shl 4)
  cpu.pc = cpu.rf.tbr
  cpu.npc = cpu.pc + 4'u32

proc readOp2(cpu: SparcCpu, insn: uint32): uint32 {.inline.} =
  if ((insn shr 13) and 1'u32) != 0'u32:
    cast[uint32](sext(insn and 0x1FFF'u32, 13))
  else:
    cpu.rf.readReg(insn and 0x1F'u32)

proc step*(cpu: var SparcCpu) =
  if cpu.halted:
    return

  let insn = cpu.load32(cpu.pc)
  cpu.cycles += 1'u64

  let curPc = cpu.pc
  let curNpc = cpu.npc
  var nextPc = curNpc
  var nextNpc = curNpc + 4'u32

  let op = (insn shr 30) and 3'u32

  case op
  of 1'u32:
    # CALL disp30: %o7 = PC; delayed jump to PC + (disp30 << 2)
    cpu.rf.writeReg(15'u32, curPc)
    let disp = cast[uint32](sext(insn and 0x3FFFFFFF'u32, 30)) shl 2
    nextNpc = curPc + disp
  of 0'u32:
    let op2 = (insn shr 22) and 7'u32
    let rd = (insn shr 25) and 31'u32
    case op2
    of 4'u32:
      # SETHI / NOP
      cpu.rf.writeReg(rd, (insn and 0x3FFFFF'u32) shl 10)
    of 2'u32:
      # Bicc
      let annul = ((insn shr 29) and 1'u32) != 0'u32
      let cond = (insn shr 25) and 0xF'u32
      let taken = evalCond(cond, cpu.rf.icc())
      let disp = cast[uint32](sext(insn and 0x3FFFFF'u32, 22)) shl 2
      if taken:
        nextNpc = curPc + disp
        if annul and cond == 8'u32: # BA,a skips delay slot
          nextPc = nextNpc
          nextNpc = nextPc + 4'u32
      else:
        if annul:
          nextPc = curNpc + 4'u32
          nextNpc = nextPc + 4'u32
    else:
      cpu.raiseTrap(TT_ILLEGAL_INSN)
      return
  of 2'u32:
    # Format 3 ALU / Control
    let rd = (insn shr 25) and 31'u32
    let op3 = (insn shr 19) and 0x3F'u32
    let rs1 = (insn shr 14) and 31'u32
    let v1 = cpu.rf.readReg(rs1)
    let v2 = cpu.readOp2(insn)

    case op3
    of 0x00'u32: cpu.rf.writeReg(rd, v1 + v2) # ADD
    of 0x01'u32: cpu.rf.writeReg(rd, v1 and v2) # AND
    of 0x02'u32: cpu.rf.writeReg(rd, v1 or v2) # OR
    of 0x03'u32: cpu.rf.writeReg(rd, v1 xor v2) # XOR
    of 0x04'u32: cpu.rf.writeReg(rd, v1 - v2) # SUB
    of 0x05'u32: cpu.rf.writeReg(rd, v1 and not v2) # ANDN
    of 0x06'u32: cpu.rf.writeReg(rd, v1 or not v2) # ORN
    of 0x07'u32: cpu.rf.writeReg(rd, not (v1 xor v2)) # XNOR
    of 0x08'u32: # ADDX
      let cin = cpu.rf.icc() and ICC_C
      cpu.rf.writeReg(rd, v1 + v2 + cin)
    of 0x0A'u32: # UMUL
      let prod = uint64(v1) * uint64(v2)
      cpu.rf.y = uint32(prod shr 32)
      cpu.rf.writeReg(rd, uint32(prod))
    of 0x0B'u32: # SMUL
      let prod = int64(cast[int32](v1)) * int64(cast[int32](v2))
      cpu.rf.y = uint32(cast[uint64](prod) shr 32)
      cpu.rf.writeReg(rd, uint32(cast[uint64](prod)))
    of 0x0C'u32: # SUBX
      let bin = cpu.rf.icc() and ICC_C
      cpu.rf.writeReg(rd, v1 - v2 - bin)
    of 0x0E'u32: # UDIV
      if v2 == 0'u32:
        cpu.raiseTrap(TT_DIV_ZERO); return
      let num = (uint64(cpu.rf.y) shl 32) or uint64(v1)
      let q = num div uint64(v2)
      cpu.rf.writeReg(rd, if q > 0xFFFFFFFF'u64: 0xFFFFFFFF'u32 else: uint32(q))
    of 0x0F'u32: # SDIV
      if v2 == 0'u32:
        cpu.raiseTrap(TT_DIV_ZERO); return
      let num = cast[int64]((uint64(cpu.rf.y) shl 32) or uint64(v1))
      let den = int64(cast[int32](v2))
      let q = num div den
      if q > 0x7FFFFFFF'i64: cpu.rf.writeReg(rd, 0x7FFFFFFF'u32)
      elif q < -0x80000000'i64: cpu.rf.writeReg(rd, 0x80000000'u32)
      else: cpu.rf.writeReg(rd, cast[uint32](int32(q)))

    of 0x10'u32: # ADDcc
      let r = v1 + v2
      cpu.rf.setIcc(calcIccAdd(v1, v2, 0'u32, r))
      cpu.rf.writeReg(rd, r)
    of 0x11'u32: # ANDcc
      let r = v1 and v2
      cpu.rf.setIcc(calcIccLogic(r))
      cpu.rf.writeReg(rd, r)
    of 0x12'u32: # ORcc
      let r = v1 or v2
      cpu.rf.setIcc(calcIccLogic(r))
      cpu.rf.writeReg(rd, r)
    of 0x13'u32: # XORcc
      let r = v1 xor v2
      cpu.rf.setIcc(calcIccLogic(r))
      cpu.rf.writeReg(rd, r)
    of 0x14'u32: # SUBcc
      let r = v1 - v2
      cpu.rf.setIcc(calcIccSub(v1, v2, 0'u32, r))
      cpu.rf.writeReg(rd, r)
    of 0x18'u32: # ADDXcc
      let cin = cpu.rf.icc() and ICC_C
      let r = v1 + v2 + cin
      cpu.rf.setIcc(calcIccAdd(v1, v2, cin, r))
      cpu.rf.writeReg(rd, r)

    of 0x20'u32, 0x22'u32: # TADDcc (0x20) / TADDccTV (0x22)
      let r = v1 + v2
      var icc = calcIccAdd(v1, v2, 0'u32, r)
      if ((v1 or v2) and 3'u32) != 0'u32:
        icc = icc or ICC_V
      if op3 == 0x22'u32 and (icc and ICC_V) != 0'u32:
        cpu.raiseTrap(TT_TAG_OVERFLOW)
        return
      cpu.rf.setIcc(icc)
      cpu.rf.writeReg(rd, r)
    of 0x21'u32, 0x23'u32: # TSUBcc (0x21) / TSUBccTV (0x23)
      let r = v1 - v2
      var icc = calcIccSub(v1, v2, 0'u32, r)
      if ((v1 or v2) and 3'u32) != 0'u32:
        icc = icc or ICC_V
      if op3 == 0x23'u32 and (icc and ICC_V) != 0'u32:
        cpu.raiseTrap(TT_TAG_OVERFLOW)
        return
      cpu.rf.setIcc(icc)
      cpu.rf.writeReg(rd, r)

    of 0x25'u32: cpu.rf.writeReg(rd, v1 shl (v2 and 31'u32)) # SLL
    of 0x26'u32: cpu.rf.writeReg(rd, v1 shr (v2 and 31'u32)) # SRL
    of 0x27'u32: cpu.rf.writeReg(rd, cast[uint32](cast[int32](v1) shr (v2 and 31'u32))) # SRA

    of 0x28'u32: cpu.rf.writeReg(rd, cpu.rf.y) # RDY
    of 0x29'u32: cpu.rf.writeReg(rd, cpu.rf.psr) # RDPSR
    of 0x2A'u32: cpu.rf.writeReg(rd, cpu.rf.wim) # RDWIM
    of 0x2B'u32: cpu.rf.writeReg(rd, cpu.rf.tbr) # RDTBR

    of 0x30'u32: cpu.rf.y = v1 xor v2 # WRY
    of 0x31'u32: # WRPSR
      cpu.rf.psr = v1 xor v2
    of 0x32'u32: # WRWIM
      cpu.rf.wim = (v1 xor v2) and 0xFF'u32
    of 0x33'u32: # WRTBR
      cpu.rf.tbr = (v1 xor v2) and 0xFFFFF000'u32

    of 0x38'u32: # JMPL
      let target = v1 + v2
      cpu.rf.writeReg(rd, curPc)
      nextNpc = target
    of 0x39'u32: # RETT
      let target = v1 + v2
      let prevCwp = (cpu.rf.cwp() + 1'u32) and 7'u32
      let ps = if (cpu.rf.psr and PSR_PS) != 0'u32: PSR_S else: 0'u32
      cpu.rf.psr = (cpu.rf.psr and not (PSR_S or PSR_CWP_MASK)) or ps or PSR_ET or prevCwp
      nextNpc = target
    of 0x3A'u32: # Ticc
      let cond = (insn shr 25) and 0xF'u32
      if evalCond(cond, cpu.rf.icc()):
        let swTrap = v2 and 0x7F'u32
        if swTrap == 0'u32:
          cpu.halted = true
          return
        cpu.raiseTrap(TT_TRAP_BASE + swTrap)
        return
    of 0x3C'u32: # SAVE
      if not cpu.rf.canSave():
        cpu.raiseTrap(TT_WINDOW_OVERFLOW)
        return
      let res = v1 + v2
      let nextCwp = (cpu.rf.cwp() - 1'u32) and 7'u32
      cpu.rf.setCwp(nextCwp)
      cpu.rf.writeReg(rd, res)
    of 0x3D'u32: # RESTORE
      if not cpu.rf.canRestore():
        cpu.raiseTrap(TT_WINDOW_UNDERFLOW)
        return
      let res = v1 + v2
      let prevCwp = (cpu.rf.cwp() + 1'u32) and 7'u32
      cpu.rf.setCwp(prevCwp)
      cpu.rf.writeReg(rd, res)
    else:
      cpu.raiseTrap(TT_ILLEGAL_INSN)
      return

  of 3'u32:
    # Format 3 Load / Store
    let rd = (insn shr 25) and 31'u32
    let op3 = (insn shr 19) and 0x3F'u32
    let rs1 = (insn shr 14) and 31'u32
    let addr0 = cpu.rf.readReg(rs1) + cpu.readOp2(insn)
    case op3
    of 0x00'u32: cpu.rf.writeReg(rd, cpu.load32(addr0)) # LD
    of 0x01'u32: cpu.rf.writeReg(rd, uint32(cpu.load8(addr0))) # LDUB
    of 0x02'u32: cpu.rf.writeReg(rd, uint32(cpu.load16(addr0))) # LDUH
    of 0x09'u32: cpu.rf.writeReg(rd, cast[uint32](int32(cast[int8](cpu.load8(addr0))))) # LDSB
    of 0x0A'u32: cpu.rf.writeReg(rd, cast[uint32](int32(cast[int16](cpu.load16(addr0))))) # LDSH
    of 0x04'u32: cpu.store32(addr0, cpu.rf.readReg(rd)) # ST
    of 0x05'u32: cpu.store8(addr0, uint8(cpu.rf.readReg(rd) and 0xFF'u32)) # STB
    of 0x06'u32: cpu.store16(addr0, uint16(cpu.rf.readReg(rd) and 0xFFFF'u32)) # STH
    else:
      cpu.raiseTrap(TT_ILLEGAL_INSN)
      return
  else:
    discard

  cpu.pc = nextPc
  cpu.npc = nextNpc

proc run*(cpu: var SparcCpu, maxSteps: uint32) =
  for _ in 0'u32..<maxSteps:
    if cpu.halted: break
    cpu.step()
