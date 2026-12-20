{.push checks: off.}

const
  MEM_CAP*   = 16384'u32
  STACK_CAP* = 8192'u32

type
  GlulxMem* = object
    ram*: array[MEM_CAP, uint8]
    memSize*: uint32
    ramStart*: uint32
    stack*: array[STACK_CAP, uint8]
    sp*: uint32
    fp*: uint32
    valBase*: uint32
    pc*: uint32
    decodingTbl*: uint32
    halted*: bool
    trapped*: uint32
    outHash*: uint64
    outChars*: uint32
    retVal*: uint32

proc reset*(m: var GlulxMem) =
  for i in 0'u32 ..< MEM_CAP:
    m.ram[i] = 0'u8
  for i in 0'u32 ..< STACK_CAP:
    m.stack[i] = 0'u8
  m.memSize = MEM_CAP
  m.ramStart = 0'u32
  m.sp = 0'u32
  m.fp = 0'u32
  m.valBase = 0'u32
  m.pc = 0'u32
  m.decodingTbl = 0'u32
  m.halted = false
  m.trapped = 0'u32
  m.outHash = 14695981039346656037'u64
  m.outChars = 0'u32
  m.retVal = 0'u32

proc read8*(m: GlulxMem, a: uint32): uint32 {.inline.} =
  if a >= m.memSize: return 0'u32
  uint32(m.ram[a])

proc read16*(m: GlulxMem, a: uint32): uint32 {.inline.} =
  if a + 1'u32 >= m.memSize: return 0'u32
  (uint32(m.ram[a]) shl 8) or uint32(m.ram[a + 1'u32])

proc read32*(m: GlulxMem, a: uint32): uint32 {.inline.} =
  if a + 3'u32 >= m.memSize: return 0'u32
  (uint32(m.ram[a]) shl 24) or
  (uint32(m.ram[a + 1'u32]) shl 16) or
  (uint32(m.ram[a + 2'u32]) shl 8) or
  uint32(m.ram[a + 3'u32])

proc write8*(m: var GlulxMem, a: uint32, v: uint32) {.inline.} =
  if a < m.memSize:
    m.ram[a] = uint8(v and 0xFF'u32)

proc write16*(m: var GlulxMem, a: uint32, v: uint32) {.inline.} =
  if a + 1'u32 < m.memSize:
    m.ram[a] = uint8((v shr 8) and 0xFF'u32)
    m.ram[a + 1'u32] = uint8(v and 0xFF'u32)

proc write32*(m: var GlulxMem, a: uint32, v: uint32) {.inline.} =
  if a + 3'u32 < m.memSize:
    m.ram[a] = uint8((v shr 24) and 0xFF'u32)
    m.ram[a + 1'u32] = uint8((v shr 16) and 0xFF'u32)
    m.ram[a + 2'u32] = uint8((v shr 8) and 0xFF'u32)
    m.ram[a + 3'u32] = uint8(v and 0xFF'u32)

proc stkRead32*(m: GlulxMem, off: uint32): uint32 {.inline.} =
  if off + 3'u32 >= STACK_CAP: return 0'u32
  (uint32(m.stack[off]) shl 24) or
  (uint32(m.stack[off + 1'u32]) shl 16) or
  (uint32(m.stack[off + 2'u32]) shl 8) or
  uint32(m.stack[off + 3'u32])

proc stkWrite32*(m: var GlulxMem, off: uint32, v: uint32) {.inline.} =
  if off + 3'u32 < STACK_CAP:
    m.stack[off] = uint8((v shr 24) and 0xFF'u32)
    m.stack[off + 1'u32] = uint8((v shr 16) and 0xFF'u32)
    m.stack[off + 2'u32] = uint8((v shr 8) and 0xFF'u32)
    m.stack[off + 3'u32] = uint8(v and 0xFF'u32)

proc push32*(m: var GlulxMem, v: uint32) {.inline.} =
  if m.sp + 4'u32 > STACK_CAP:
    m.trapped = 1'u32
    m.halted = true
    return
  m.stkWrite32(m.sp, v)
  m.sp += 4'u32

proc pop32*(m: var GlulxMem): uint32 {.inline.} =
  if m.sp < m.valBase + 4'u32:
    m.trapped = 2'u32
    m.halted = true
    return 0'u32
  m.sp -= 4'u32
  m.stkRead32(m.sp)

proc emitChar*(m: var GlulxMem, ch: uint32) {.inline.} =
  m.outHash = (m.outHash xor uint64(ch)) * 1099511628211'u64
  m.outChars += 1'u32

proc emitNum*(m: var GlulxMem, val: int32) =
  if val < 0:
    m.emitChar(uint32('-'))
    var u = uint32(-val)
    var buf: array[12, uint8]
    var k = 0
    while u > 0'u32:
      buf[k] = uint8((u mod 10'u32) + uint32('0'))
      u = u div 10'u32
      k += 1
    while k > 0:
      k -= 1
      m.emitChar(uint32(buf[k]))
  elif val == 0:
    m.emitChar(uint32('0'))
  else:
    var u = uint32(val)
    var buf: array[12, uint8]
    var k = 0
    while u > 0'u32:
      buf[k] = uint8((u mod 10'u32) + uint32('0'))
      u = u div 10'u32
      k += 1
    while k > 0:
      k -= 1
      m.emitChar(uint32(buf[k]))
