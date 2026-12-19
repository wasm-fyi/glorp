# MIPS64 R4000 48-Entry Paired-Page (Odd/Even) Joint TLB + CP0 Registers

proc r4k_jtlb_probe_simd(tags: ptr int32, validFlags: ptr int32, needle: int32): int32 {.importc, cdecl.}

const
  JTLB_ENTRIES* = 48
  # CP0 register numbers
  CP0_INDEX*    = 0
  CP0_RANDOM*   = 1
  CP0_ENTRYLO0* = 2
  CP0_ENTRYLO1* = 3
  CP0_CONTEXT*  = 4
  CP0_PAGEMASK* = 5
  CP0_WIRED*    = 6
  CP0_BADVADDR* = 8
  CP0_COUNT*    = 9
  CP0_ENTRYHI*  = 10
  CP0_COMPARE*  = 11
  CP0_STATUS*   = 12
  CP0_CAUSE*    = 13
  CP0_EPC*      = 14
  CP0_PRID*     = 15
  CP0_CONFIG*   = 16
  CP0_LLADDR*   = 17
  CP0_XCONTEXT* = 20

  # Exception codes (Cause[6:2])
  EXC_MOD*  = 1'u64
  EXC_TLBL* = 2'u64
  EXC_TLBS* = 3'u64
  EXC_SYS*  = 8'u64

type
  JtlbEntry* = object
    vpn2*: uint64     # VA[63:13] >> 13 (selects 8KiB odd/even pair)
    asid*: uint8
    global*: bool
    pfn0*: uint64     # Even page PFN
    v0*: bool
    d0*: bool
    pfn1*: uint64     # Odd page PFN
    v1*: bool
    d1*: bool
    valid*: bool

  Cp0* = object
    index*: uint64
    random*: uint64
    entryLo0*: uint64
    entryLo1*: uint64
    context*: uint64
    pageMask*: uint64
    wired*: uint64
    badVAddr*: uint64
    count*: uint64
    entryHi*: uint64
    compare*: uint64
    status*: uint64
    cause*: uint64
    epc*: uint64
    prid*: uint64
    config*: uint64
    llAddr*: uint64
    xContext*: uint64

    entries*: array[JTLB_ENTRIES, JtlbEntry]
    simdTags*: array[JTLB_ENTRIES, int32]
    simdValid*: array[JTLB_ENTRIES, int32]
    rngState*: uint32

    tlbHits*: uint64
    tlbMisses*: uint64
    tlbWrites*: uint64
    tlbProbes*: uint64
    simdProbes*: uint64

proc initCp0*(c: var Cp0) =
  c = Cp0()
  c.index = 0
  c.random = 47
  c.wired = 4
  c.status = 0x10400000'u64 # 64-bit kernel mode (KX=1, SX=1, UX=1, FR=1)
  c.prid = 0x00000430'u64   # R4000 rev 3.0
  c.config = 0x0006E463'u64
  c.rngState = 0xCAFE1234'u32

proc packTag(vpn2: uint64, asid: uint8): int32 {.inline.} =
  cast[int32](uint32((vpn2 and 0x00FFFFFF'u64) xor (uint64(asid) shl 24)))

proc nextRandom*(c: var Cp0): uint64 =
  c.rngState = c.rngState * 1664525'u32 + 1013904223'u32
  let w = uint32(c.wired and 31'u64)
  let span = uint32(JTLB_ENTRIES) - w
  c.random = uint64(w + (c.rngState mod span))
  c.random

proc writeTlbAt*(c: var Cp0, idx: int) =
  let slot = idx mod JTLB_ENTRIES
  let vpn2 = c.entryHi shr 13
  let asid = uint8(c.entryHi and 0xFF'u64)
  let g = ((c.entryLo0 and 1'u64) != 0) and ((c.entryLo1 and 1'u64) != 0)
  c.entries[slot] = JtlbEntry(
    vpn2: vpn2,
    asid: asid,
    global: g,
    pfn0: (c.entryLo0 shr 6) and 0x00FFFFFF'u64,
    v0: (c.entryLo0 and 2'u64) != 0,
    d0: (c.entryLo0 and 4'u64) != 0,
    pfn1: (c.entryLo1 shr 6) and 0x00FFFFFF'u64,
    v1: (c.entryLo1 and 2'u64) != 0,
    d1: (c.entryLo1 and 4'u64) != 0,
    valid: true
  )
  c.simdTags[slot] = packTag(vpn2, asid)
  c.simdValid[slot] = 1'i32
  c.tlbWrites += 1

proc probeTlb*(c: var Cp0, va: uint64, asid: uint8): int =
  let vpn2 = va shr 13
  let needle = packTag(vpn2, asid)
  c.simdProbes += 1
  let hit = r4k_jtlb_probe_simd(addr c.simdTags[0], addr c.simdValid[0], needle)
  if hit >= 0:
    let e = c.entries[int(hit)]
    if e.valid and e.vpn2 == vpn2 and (e.global or e.asid == asid):
      return int(hit)
  # Fallback scan for Global entries with mismatched ASID
  for i in 0 ..< JTLB_ENTRIES:
    let e = c.entries[i]
    if e.valid and e.vpn2 == vpn2 and (e.global or e.asid == asid):
      return i
  -1

proc tlbp*(c: var Cp0) =
  c.tlbProbes += 1
  let asid = uint8(c.entryHi and 0xFF'u64)
  let idx = c.probeTlb(c.entryHi, asid)
  if idx >= 0:
    c.index = uint64(idx)
  else:
    c.index = 0x80000000'u64

proc tlbr*(c: var Cp0) =
  let idx = int(c.index and 63'u64) mod JTLB_ENTRIES
  let e = c.entries[idx]
  c.entryHi = (e.vpn2 shl 13) or uint64(e.asid)
  let gBit = if e.global: 1'u64 else: 0'u64
  c.entryLo0 = (e.pfn0 shl 6) or (if e.d0: 4'u64 else: 0'u64) or (if e.v0: 2'u64 else: 0'u64) or gBit
  c.entryLo1 = (e.pfn1 shl 6) or (if e.d1: 4'u64 else: 0'u64) or (if e.v1: 2'u64 else: 0'u64) or gBit

proc readCp0*(c: Cp0, reg: int): uint64 =
  case reg
  of CP0_INDEX: c.index
  of CP0_RANDOM: c.random
  of CP0_ENTRYLO0: c.entryLo0
  of CP0_ENTRYLO1: c.entryLo1
  of CP0_CONTEXT: c.context
  of CP0_PAGEMASK: c.pageMask
  of CP0_WIRED: c.wired
  of CP0_BADVADDR: c.badVAddr
  of CP0_COUNT: c.count
  of CP0_ENTRYHI: c.entryHi
  of CP0_COMPARE: c.compare
  of CP0_STATUS: c.status
  of CP0_CAUSE: c.cause
  of CP0_EPC: c.epc
  of CP0_PRID: c.prid
  of CP0_CONFIG: c.config
  of CP0_LLADDR: c.llAddr
  of CP0_XCONTEXT: c.xContext
  else: 0'u64

proc writeCp0*(c: var Cp0, reg: int, val: uint64) =
  case reg
  of CP0_INDEX: c.index = val and 63'u64
  of CP0_ENTRYLO0: c.entryLo0 = val
  of CP0_ENTRYLO1: c.entryLo1 = val
  of CP0_CONTEXT: c.context = val
  of CP0_PAGEMASK: c.pageMask = val
  of CP0_WIRED: c.wired = val and 31'u64
  of CP0_COUNT: c.count = val
  of CP0_ENTRYHI: c.entryHi = val
  of CP0_COMPARE: c.compare = val
  of CP0_STATUS: c.status = val
  of CP0_CAUSE: c.cause = (c.cause and not 0x300'u64) or (val and 0x300'u64)
  of CP0_EPC: c.epc = val
  of CP0_LLADDR: c.llAddr = val
  of CP0_XCONTEXT: c.xContext = val
  else: discard

proc translateVa*(c: var Cp0, va: uint64, isWrite: bool, paOut: var uint64, excOut: var uint64): bool =
  # KSEG0 / KSEG1 unmapped kernel segments: 0xFFFFFFFF80000000 .. 0xFFFFFFFFBFFFFFFF
  let seg = va shr 29
  if (va and 0xFFFFFFFF80000000'u64) == 0xFFFFFFFF80000000'u64 and
     (va <= 0xFFFFFFFFBFFFFFFF'u64):
    paOut = va and 0x1FFFFFFF'u64
    return true
  # Also support CKSEG0 32-bit sign-extended alias
  if seg == 0xFFFFFFFFFFFFFFFC'u64 or seg == 0xFFFFFFFFFFFFFFFD'u64:
    paOut = va and 0x1FFFFFFF'u64
    return true

  let asid = uint8(c.entryHi and 0xFF'u64)
  let slot = c.probeTlb(va, asid)
  if slot < 0:
    c.tlbMisses += 1
    excOut = if isWrite: EXC_TLBS else: EXC_TLBL
    return false

  let e = c.entries[slot]
  let isOdd = ((va shr 12) and 1'u64) != 0
  let v = if isOdd: e.v1 else: e.v0
  let d = if isOdd: e.d1 else: e.d0
  let pfn = if isOdd: e.pfn1 else: e.pfn0

  if not v:
    c.tlbMisses += 1
    excOut = if isWrite: EXC_TLBS else: EXC_TLBL
    return false
  if isWrite and not d:
    excOut = EXC_MOD
    return false

  c.tlbHits += 1
  paOut = (pfn shl 12) or (va and 0xFFF'u64)
  true
