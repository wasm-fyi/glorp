{.push checks: off.}

import memory
import huffman

const
  OP_NOP          = 0x00'u32
  OP_ADD          = 0x10'u32
  OP_SUB          = 0x11'u32
  OP_MUL          = 0x12'u32
  OP_DIV          = 0x13'u32
  OP_MOD          = 0x14'u32
  OP_NEG          = 0x15'u32
  OP_BITAND       = 0x18'u32
  OP_BITOR        = 0x19'u32
  OP_BITXOR       = 0x1A'u32
  OP_BITNOT       = 0x1B'u32
  OP_SHIFTL       = 0x1C'u32
  OP_SSHIFTR      = 0x1D'u32
  OP_USHIFTR      = 0x1E'u32
  OP_JUMP         = 0x20'u32
  OP_JZ           = 0x22'u32
  OP_JNZ          = 0x23'u32
  OP_JEQ          = 0x24'u32
  OP_JNE          = 0x25'u32
  OP_JLT          = 0x26'u32
  OP_JGE          = 0x27'u32
  OP_JGT          = 0x28'u32
  OP_JLE          = 0x29'u32
  OP_JLTU         = 0x2A'u32
  OP_JGEU         = 0x2B'u32
  OP_JGTU         = 0x2C'u32
  OP_JLEU         = 0x2D'u32
  OP_CALL         = 0x30'u32
  OP_RETURN       = 0x31'u32
  OP_TAILCALL     = 0x34'u32
  OP_COPY         = 0x40'u32
  OP_COPYS        = 0x41'u32
  OP_COPYB        = 0x42'u32
  OP_ALOAD        = 0x48'u32
  OP_ALOADS       = 0x49'u32
  OP_ALOADB       = 0x4A'u32
  OP_ALOADBIT     = 0x4B'u32
  OP_ASTORE       = 0x4C'u32
  OP_ASTORES      = 0x4D'u32
  OP_ASTOREB      = 0x4E'u32
  OP_ASTOREBIT    = 0x4F'u32
  OP_STKCOUNT     = 0x50'u32
  OP_STKPEEK      = 0x51'u32
  OP_STKSWAP      = 0x52'u32
  OP_STKROLL      = 0x53'u32
  OP_STKCOPY      = 0x54'u32
  OP_STREAMCHAR   = 0x70'u32
  OP_STREAMNUM    = 0x71'u32
  OP_STREAMSTR    = 0x72'u32
  OP_GESTALT      = 0x100'u32
  OP_QUIT         = 0x102'u32
  OP_LINEARSEARCH = 0x150'u32
  OP_BINARYSEARCH = 0x151'u32
  OP_LINKEDSEARCH = 0x152'u32
  OP_CALLF        = 0x160'u32
  OP_CALLFI       = 0x161'u32
  OP_CALLFII      = 0x162'u32
  OP_CALLFIII     = 0x163'u32
  OP_MZERO        = 0x170'u32
  OP_MCOPY        = 0x171'u32

type
  StoreDest = object
    kind: uint32
    addr0: uint32

proc signExt8(v: uint32): uint32 {.inline.} =
  if (v and 0x80'u32) != 0'u32: v or 0xFFFFFF00'u32 else: v

proc signExt16(v: uint32): uint32 {.inline.} =
  if (v and 0x8000'u32) != 0'u32: v or 0xFFFF0000'u32 else: v

proc decodeModes(m: GlulxMem, pc: var uint32, count: int32, modes: var array[8, uint32]) =
  let nbytes = (count + 1) shr 1
  for i in 0 ..< nbytes:
    let b = m.read8(pc)
    pc += 1'u32
    modes[i * 2] = b and 0x0F'u32
    if i * 2 + 1 < count:
      modes[i * 2 + 1] = (b shr 4) and 0x0F'u32

proc readLoadOp(m: var GlulxMem, mode: uint32): uint32 =
  case mode
  of 0'u32:
    0'u32
  of 1'u32:
    let v = signExt8(m.read8(m.pc))
    m.pc += 1'u32
    v
  of 2'u32:
    let v = signExt16(m.read16(m.pc))
    m.pc += 2'u32
    v
  of 3'u32:
    let v = m.read32(m.pc)
    m.pc += 4'u32
    v
  of 5'u32:
    let a = m.read8(m.pc)
    m.pc += 1'u32
    m.read32(a)
  of 6'u32:
    let a = m.read16(m.pc)
    m.pc += 2'u32
    m.read32(a)
  of 7'u32:
    let a = m.read32(m.pc)
    m.pc += 4'u32
    m.read32(a)
  of 8'u32:
    m.pop32()
  of 9'u32:
    let off = m.read8(m.pc)
    m.pc += 1'u32
    m.stkRead32(m.fp + off)
  of 10'u32:
    let off = m.read16(m.pc)
    m.pc += 2'u32
    m.stkRead32(m.fp + off)
  of 11'u32:
    let off = m.read32(m.pc)
    m.pc += 4'u32
    m.stkRead32(m.fp + off)
  of 13'u32:
    let a = m.ramStart + m.read8(m.pc)
    m.pc += 1'u32
    m.read32(a)
  of 14'u32:
    let a = m.ramStart + m.read16(m.pc)
    m.pc += 2'u32
    m.read32(a)
  of 15'u32:
    let a = m.ramStart + m.read32(m.pc)
    m.pc += 4'u32
    m.read32(a)
  else:
    0'u32

proc readStoreOp(m: var GlulxMem, mode: uint32): StoreDest =
  case mode
  of 0'u32:
    StoreDest(kind: 0'u32, addr0: 0'u32)
  of 5'u32:
    let a = m.read8(m.pc)
    m.pc += 1'u32
    StoreDest(kind: 1'u32, addr0: a)
  of 6'u32:
    let a = m.read16(m.pc)
    m.pc += 2'u32
    StoreDest(kind: 1'u32, addr0: a)
  of 7'u32:
    let a = m.read32(m.pc)
    m.pc += 4'u32
    StoreDest(kind: 1'u32, addr0: a)
  of 8'u32:
    StoreDest(kind: 3'u32, addr0: 0'u32)
  of 9'u32:
    let off = m.read8(m.pc)
    m.pc += 1'u32
    StoreDest(kind: 2'u32, addr0: off)
  of 10'u32:
    let off = m.read16(m.pc)
    m.pc += 2'u32
    StoreDest(kind: 2'u32, addr0: off)
  of 11'u32:
    let off = m.read32(m.pc)
    m.pc += 4'u32
    StoreDest(kind: 2'u32, addr0: off)
  of 13'u32:
    let a = m.ramStart + m.read8(m.pc)
    m.pc += 1'u32
    StoreDest(kind: 1'u32, addr0: a)
  of 14'u32:
    let a = m.ramStart + m.read16(m.pc)
    m.pc += 2'u32
    StoreDest(kind: 1'u32, addr0: a)
  of 15'u32:
    let a = m.ramStart + m.read32(m.pc)
    m.pc += 4'u32
    StoreDest(kind: 1'u32, addr0: a)
  else:
    StoreDest(kind: 0'u32, addr0: 0'u32)

proc writeStore(m: var GlulxMem, dst: StoreDest, val: uint32, width: uint32 = 4'u32) =
  case dst.kind
  of 0'u32:
    discard
  of 1'u32:
    if width == 4'u32: m.write32(dst.addr0, val)
    elif width == 2'u32: m.write16(dst.addr0, val)
    else: m.write8(dst.addr0, val)
  of 2'u32:
    m.stkWrite32(m.fp + dst.addr0, val)
  of 3'u32:
    m.push32(val)
  else:
    discard

proc doBranch(m: var GlulxMem, off: uint32) {.inline.} =
  let soff = cast[int32](off)
  if soff == 0:
    m.retVal = 0'u32
    m.halted = true
  elif soff == 1:
    m.retVal = 1'u32
    m.halted = true
  else:
    m.pc = uint32(int32(m.pc) + soff - 2)

proc enterFunction(m: var GlulxMem, funcAddr: uint32, args: openArray[uint32], argc: uint32) =
  let ftype = m.read8(funcAddr)
  var p = funcAddr + 1'u32
  var localsBytes = 0'u32
  while true:
    let ltype = m.read8(p)
    let lcnt = m.read8(p + 1'u32)
    p += 2'u32
    if ltype == 0'u32 and lcnt == 0'u32:
      break
    localsBytes += ltype * lcnt
  # Align localsBytes to 4 bytes
  localsBytes = (localsBytes + 3'u32) and (not 3'u32)

  m.fp = m.sp
  for i in 0'u32 ..< localsBytes:
    m.stack[m.fp + i] = 0'u8
  m.sp = m.fp + localsBytes
  m.valBase = m.sp

  if ftype == 0xC1'u32:
    var i = 0'u32
    while i < argc and (i * 4'u32 + 3'u32) < localsBytes:
      m.stkWrite32(m.fp + i * 4'u32, args[i])
      i += 1'u32
  elif ftype == 0xC0'u32:
    var i = argc
    while i > 0'u32:
      i -= 1'u32
      m.push32(args[i])
    m.push32(argc)
  m.pc = p

proc callFunction(m: var GlulxMem, funcAddr: uint32, args: openArray[uint32], argc: uint32, dst: StoreDest) =
  m.push32(dst.kind)
  m.push32(dst.addr0)
  m.push32(m.pc)
  m.push32(m.fp)
  m.push32(m.valBase)
  m.enterFunction(funcAddr, args, argc)

proc returnFromFunction(m: var GlulxMem, val: uint32) =
  if m.fp <= 20'u32 and m.sp >= 20'u32:
    # Check if top-level call stub
    discard
  m.sp = m.fp
  if m.sp < 20'u32:
    m.retVal = val
    m.halted = true
    return
  let oldValBase = m.stkRead32(m.sp - 4'u32)
  let oldFp = m.stkRead32(m.sp - 8'u32)
  let oldPc = m.stkRead32(m.sp - 12'u32)
  let destAddr = m.stkRead32(m.sp - 16'u32)
  let destKind = m.stkRead32(m.sp - 20'u32)
  m.sp -= 20'u32
  if oldFp == 0xFFFFFFFF'u32:
    m.retVal = val
    m.halted = true
    return
  m.valBase = oldValBase
  m.fp = oldFp
  m.pc = oldPc
  m.writeStore(StoreDest(kind: destKind, addr0: destAddr), val)

proc searchCompare(m: GlulxMem, key: uint32, keySize: uint32, structAddr: uint32, keyOff: uint32, opts: uint32): int32 =
  let keyAddr = structAddr + keyOff
  if (opts and 1'u32) == 0'u32 and keySize <= 4'u32:
    var sv: uint32
    var kv: uint32
    if keySize == 1'u32:
      sv = m.read8(keyAddr)
      kv = key and 0xFF'u32
    elif keySize == 2'u32:
      sv = m.read16(keyAddr)
      kv = key and 0xFFFF'u32
    else:
      sv = m.read32(keyAddr)
      kv = key
    if sv < kv: return -1'i32
    if sv > kv: return 1'i32
    return 0'i32
  else:
    for i in 0'u32 ..< keySize:
      let sb = m.read8(keyAddr + i)
      let kb = m.read8(key + i)
      if sb < kb: return -1'i32
      if sb > kb: return 1'i32
    return 0'i32

proc isZeroKey(m: GlulxMem, keySize: uint32, structAddr: uint32, keyOff: uint32): bool =
  for i in 0'u32 ..< keySize:
    if m.read8(structAddr + keyOff + i) != 0'u32: return false
  true

proc loadImage*(m: var GlulxMem, img: openArray[uint8], len: uint32): bool =
  m.reset()
  if len > MEM_CAP or len < 36'u32: return false
  for i in 0'u32 ..< len:
    m.ram[i] = img[i]
  if m.read32(0'u32) != 0x476C756C'u32: return false # "Glul"
  m.ramStart = m.read32(8'u32)
  m.memSize = m.read32(16'u32)
  if m.memSize > MEM_CAP: m.memSize = MEM_CAP
  let startFunc = m.read32(24'u32)
  m.decodingTbl = m.read32(28'u32)
  # Push top-level sentinel call stub
  m.push32(0'u32)
  m.push32(0'u32)
  m.push32(0'u32)
  m.push32(0xFFFFFFFF'u32)
  m.push32(0'u32)
  var emptyArgs: array[1, uint32]
  m.enterFunction(startFunc, emptyArgs, 0'u32)
  true

proc runGlulx*(m: var GlulxMem, maxSteps: uint32 = 200000'u32): uint32 =
  var steps = 0'u32
  var modes: array[8, uint32]
  var args: array[8, uint32]

  while not m.halted and steps < maxSteps:
    steps += 1'u32
    let b0 = m.read8(m.pc)
    var op: uint32
    if b0 < 0x80'u32:
      op = b0
      m.pc += 1'u32
    elif b0 < 0xC0'u32:
      op = m.read16(m.pc) and 0x3FFF'u32
      m.pc += 2'u32
    else:
      op = m.read32(m.pc) and 0x1FFFFFFF'u32
      m.pc += 4'u32

    case op
    of OP_NOP:
      discard
    of OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_MOD, OP_BITAND, OP_BITOR, OP_BITXOR,
       OP_SHIFTL, OP_SSHIFTR, OP_USHIFTR:
      m.decodeModes(m.pc, 3, modes)
      let a = m.readLoadOp(modes[0])
      let b = m.readLoadOp(modes[1])
      let dst = m.readStoreOp(modes[2])
      var res = 0'u32
      if op == OP_ADD: res = a + b
      elif op == OP_SUB: res = a - b
      elif op == OP_MUL: res = a * b
      elif op == OP_DIV:
        let sb = cast[int32](b)
        res = if sb != 0: cast[uint32](cast[int32](a) div sb) else: 0'u32
      elif op == OP_MOD:
        let sb = cast[int32](b)
        res = if sb != 0: cast[uint32](cast[int32](a) mod sb) else: 0'u32
      elif op == OP_BITAND: res = a and b
      elif op == OP_BITOR: res = a or b
      elif op == OP_BITXOR: res = a xor b
      elif op == OP_SHIFTL:
        res = if b >= 32'u32: 0'u32 else: (a shl b)
      elif op == OP_SSHIFTR:
        let sa = cast[int32](a)
        res = if b >= 32'u32: (if sa < 0: 0xFFFFFFFF'u32 else: 0'u32) else: cast[uint32](sa shr b)
      else:
        res = if b >= 32'u32: 0'u32 else: (a shr b)
      m.writeStore(dst, res)

    of OP_NEG, OP_BITNOT, OP_COPY, OP_COPYS, OP_COPYB:
      m.decodeModes(m.pc, 2, modes)
      let a = m.readLoadOp(modes[0])
      let dst = m.readStoreOp(modes[1])
      if op == OP_NEG: m.writeStore(dst, cast[uint32](-cast[int32](a)))
      elif op == OP_BITNOT: m.writeStore(dst, not a)
      elif op == OP_COPY: m.writeStore(dst, a, 4'u32)
      elif op == OP_COPYS: m.writeStore(dst, a and 0xFFFF'u32, 2'u32)
      else: m.writeStore(dst, a and 0xFF'u32, 1'u32)

    of OP_JUMP:
      m.decodeModes(m.pc, 1, modes)
      let off = m.readLoadOp(modes[0])
      m.doBranch(off)

    of OP_JZ, OP_JNZ:
      m.decodeModes(m.pc, 2, modes)
      let a = m.readLoadOp(modes[0])
      let off = m.readLoadOp(modes[1])
      if (op == OP_JZ and a == 0'u32) or (op == OP_JNZ and a != 0'u32):
        m.doBranch(off)

    of OP_JEQ, OP_JNE, OP_JLT, OP_JGE, OP_JGT, OP_JLE, OP_JLTU, OP_JGEU, OP_JGTU, OP_JLEU:
      m.decodeModes(m.pc, 3, modes)
      let a = m.readLoadOp(modes[0])
      let b = m.readLoadOp(modes[1])
      let off = m.readLoadOp(modes[2])
      let sa = cast[int32](a)
      let sb = cast[int32](b)
      var take = false
      if op == OP_JEQ: take = a == b
      elif op == OP_JNE: take = a != b
      elif op == OP_JLT: take = sa < sb
      elif op == OP_JGE: take = sa >= sb
      elif op == OP_JGT: take = sa > sb
      elif op == OP_JLE: take = sa <= sb
      elif op == OP_JLTU: take = a < b
      elif op == OP_JGEU: take = a >= b
      elif op == OP_JGTU: take = a > b
      else: take = a <= b
      if take: m.doBranch(off)

    of OP_CALL:
      m.decodeModes(m.pc, 3, modes)
      let faddr = m.readLoadOp(modes[0])
      let argc = m.readLoadOp(modes[1])
      let dst = m.readStoreOp(modes[2])
      let n = if argc > 8'u32: 8'u32 else: argc
      for i in 0'u32 ..< n:
        args[i] = m.pop32()
      m.callFunction(faddr, args, n, dst)

    of OP_CALLF, OP_CALLFI, OP_CALLFII, OP_CALLFIII:
      let argc = (op - OP_CALLF)
      m.decodeModes(m.pc, int32(argc + 2'u32), modes)
      let faddr = m.readLoadOp(modes[0])
      for i in 0'u32 ..< argc:
        args[i] = m.readLoadOp(modes[1'u32 + i])
      let dst = m.readStoreOp(modes[1'u32 + argc])
      m.callFunction(faddr, args, argc, dst)

    of OP_TAILCALL:
      m.decodeModes(m.pc, 2, modes)
      let faddr = m.readLoadOp(modes[0])
      let argc = m.readLoadOp(modes[1])
      let n = if argc > 8'u32: 8'u32 else: argc
      for i in 0'u32 ..< n:
        args[i] = m.pop32()
      m.sp = m.fp
      m.enterFunction(faddr, args, n)

    of OP_RETURN:
      m.decodeModes(m.pc, 1, modes)
      let v = m.readLoadOp(modes[0])
      m.returnFromFunction(v)

    of OP_ALOAD, OP_ALOADS, OP_ALOADB:
      m.decodeModes(m.pc, 3, modes)
      let base = m.readLoadOp(modes[0])
      let idx = cast[int32](m.readLoadOp(modes[1]))
      let dst = m.readStoreOp(modes[2])
      if op == OP_ALOAD:
        m.writeStore(dst, m.read32(uint32(int32(base) + idx * 4)))
      elif op == OP_ALOADS:
        m.writeStore(dst, m.read16(uint32(int32(base) + idx * 2)))
      else:
        m.writeStore(dst, m.read8(uint32(int32(base) + idx)))

    of OP_ALOADBIT:
      m.decodeModes(m.pc, 3, modes)
      let base = m.readLoadOp(modes[0])
      let bitIdx = cast[int32](m.readLoadOp(modes[1]))
      let dst = m.readStoreOp(modes[2])
      let byteOff = bitIdx shr 3
      let bitInByte = uint32(bitIdx and 7)
      let v = (m.read8(uint32(int32(base) + byteOff)) shr bitInByte) and 1'u32
      m.writeStore(dst, v)

    of OP_ASTORE, OP_ASTORES, OP_ASTOREB:
      m.decodeModes(m.pc, 3, modes)
      let base = m.readLoadOp(modes[0])
      let idx = cast[int32](m.readLoadOp(modes[1]))
      let val = m.readLoadOp(modes[2])
      if op == OP_ASTORE:
        m.write32(uint32(int32(base) + idx * 4), val)
      elif op == OP_ASTORES:
        m.write16(uint32(int32(base) + idx * 2), val)
      else:
        m.write8(uint32(int32(base) + idx), val)

    of OP_ASTOREBIT:
      m.decodeModes(m.pc, 3, modes)
      let base = m.readLoadOp(modes[0])
      let bitIdx = cast[int32](m.readLoadOp(modes[1]))
      let val = m.readLoadOp(modes[2])
      let addr0 = uint32(int32(base) + (bitIdx shr 3))
      let mask = 1'u32 shl uint32(bitIdx and 7)
      var b = m.read8(addr0)
      if val != 0'u32: b = b or mask else: b = b and (not mask)
      m.write8(addr0, b)

    of OP_STKCOUNT:
      m.decodeModes(m.pc, 1, modes)
      let dst = m.readStoreOp(modes[0])
      let cnt = (m.sp - m.valBase) shr 2
      m.writeStore(dst, cnt)

    of OP_STKPEEK:
      m.decodeModes(m.pc, 2, modes)
      let idx = m.readLoadOp(modes[0])
      let dst = m.readStoreOp(modes[1])
      let cnt = (m.sp - m.valBase) shr 2
      let v = if idx < cnt: m.stkRead32(m.sp - (idx + 1'u32) * 4'u32) else: 0'u32
      m.writeStore(dst, v)

    of OP_STKSWAP:
      if m.sp >= m.valBase + 8'u32:
        let a = m.stkRead32(m.sp - 4'u32)
        let b = m.stkRead32(m.sp - 8'u32)
        m.stkWrite32(m.sp - 4'u32, b)
        m.stkWrite32(m.sp - 8'u32, a)

    of OP_STKROLL:
      m.decodeModes(m.pc, 2, modes)
      let n = m.readLoadOp(modes[0])
      let k = cast[int32](m.readLoadOp(modes[1]))
      let cnt = (m.sp - m.valBase) shr 2
      if n > 0'u32 and n <= cnt:
        var tmp: array[64, uint32]
        let baseOff = m.sp - n * 4'u32
        var shift = k mod int32(n)
        if shift < 0: shift += int32(n)
        for i in 0'u32 ..< n:
          tmp[i] = m.stkRead32(baseOff + i * 4'u32)
        for i in 0'u32 ..< n:
          let dstIdx = (uint32(i) + uint32(shift)) mod n
          m.stkWrite32(baseOff + dstIdx * 4'u32, tmp[i])

    of OP_STKCOPY:
      m.decodeModes(m.pc, 1, modes)
      let n = m.readLoadOp(modes[0])
      let cnt = (m.sp - m.valBase) shr 2
      if n <= cnt:
        let baseOff = m.sp - n * 4'u32
        for i in 0'u32 ..< n:
          m.push32(m.stkRead32(baseOff + i * 4'u32))

    of OP_STREAMCHAR:
      m.decodeModes(m.pc, 1, modes)
      let ch = m.readLoadOp(modes[0])
      m.emitChar(ch and 0xFF'u32)

    of OP_STREAMNUM:
      m.decodeModes(m.pc, 1, modes)
      let v = cast[int32](m.readLoadOp(modes[0]))
      m.emitNum(v)

    of OP_STREAMSTR:
      m.decodeModes(m.pc, 1, modes)
      let addr0 = m.readLoadOp(modes[0])
      m.streamString(addr0)

    of OP_GESTALT:
      m.decodeModes(m.pc, 3, modes)
      let sel = m.readLoadOp(modes[0])
      discard m.readLoadOp(modes[1])
      let dst = m.readStoreOp(modes[2])
      let res = if sel == 0'u32: 0x00030102'u32 elif sel == 1'u32: 1'u32 else: 0'u32
      m.writeStore(dst, res)

    of OP_QUIT:
      m.halted = true

    of OP_LINEARSEARCH:
      m.decodeModes(m.pc, 8, modes)
      let key = m.readLoadOp(modes[0])
      let keySize = m.readLoadOp(modes[1])
      let start = m.readLoadOp(modes[2])
      let structSize = m.readLoadOp(modes[3])
      let numStructs = m.readLoadOp(modes[4])
      let keyOff = m.readLoadOp(modes[5])
      let opts = m.readLoadOp(modes[6])
      let dst = m.readStoreOp(modes[7])
      var found = if (opts and 4'u32) != 0'u32: 0xFFFFFFFF'u32 else: 0'u32
      var idx = 0'u32
      while idx < numStructs or numStructs == 0xFFFFFFFF'u32:
        let sa = start + idx * structSize
        if (opts and 2'u32) != 0'u32 and m.isZeroKey(keySize, sa, keyOff):
          break
        if m.searchCompare(key, keySize, sa, keyOff, opts) == 0'i32:
          found = if (opts and 4'u32) != 0'u32: idx else: sa
          break
        idx += 1'u32
      m.writeStore(dst, found)

    of OP_BINARYSEARCH:
      m.decodeModes(m.pc, 8, modes)
      let key = m.readLoadOp(modes[0])
      let keySize = m.readLoadOp(modes[1])
      let start = m.readLoadOp(modes[2])
      let structSize = m.readLoadOp(modes[3])
      let numStructs = m.readLoadOp(modes[4])
      let keyOff = m.readLoadOp(modes[5])
      let opts = m.readLoadOp(modes[6])
      let dst = m.readStoreOp(modes[7])
      var found = if (opts and 4'u32) != 0'u32: 0xFFFFFFFF'u32 else: 0'u32
      var lo = 0'i32
      var hi = int32(numStructs) - 1'i32
      while lo <= hi:
        let mid = (lo + hi) shr 1
        let sa = start + uint32(mid) * structSize
        let c = m.searchCompare(key, keySize, sa, keyOff, opts)
        if c == 0'i32:
          found = if (opts and 4'u32) != 0'u32: uint32(mid) else: sa
          break
        elif c < 0'i32:
          lo = mid + 1'i32
        else:
          hi = mid - 1'i32
      m.writeStore(dst, found)

    of OP_LINKEDSEARCH:
      m.decodeModes(m.pc, 7, modes)
      let key = m.readLoadOp(modes[0])
      let keySize = m.readLoadOp(modes[1])
      var cur = m.readLoadOp(modes[2])
      let keyOff = m.readLoadOp(modes[3])
      let nextOff = m.readLoadOp(modes[4])
      let opts = m.readLoadOp(modes[5])
      let dst = m.readStoreOp(modes[6])
      var found = 0'u32
      var guard = 0'u32
      while cur != 0'u32 and guard < 2048'u32:
        guard += 1'u32
        if (opts and 2'u32) != 0'u32 and m.isZeroKey(keySize, cur, keyOff):
          break
        if m.searchCompare(key, keySize, cur, keyOff, opts) == 0'i32:
          found = cur
          break
        cur = m.read32(cur + nextOff)
      m.writeStore(dst, found)

    of OP_MZERO:
      m.decodeModes(m.pc, 2, modes)
      let cnt = m.readLoadOp(modes[0])
      let addr0 = m.readLoadOp(modes[1])
      for i in 0'u32 ..< cnt:
        m.write8(addr0 + i, 0'u32)

    of OP_MCOPY:
      m.decodeModes(m.pc, 3, modes)
      let cnt = m.readLoadOp(modes[0])
      let src = m.readLoadOp(modes[1])
      let dst = m.readLoadOp(modes[2])
      if dst < src:
        for i in 0'u32 ..< cnt:
          m.write8(dst + i, m.read8(src + i))
      elif dst > src:
        var i = cnt
        while i > 0'u32:
          i -= 1'u32
          m.write8(dst + i, m.read8(src + i))

    else:
      m.trapped = 99'u32
      m.halted = true

  steps
