# SPARC v8 136-entry physical register ring (8 overlapping windows x 16 + 8 globals)
# plus PSR (CWP/ICC/ET/S/PS), WIM (8-bit window invalid mask), TBR, and Y register.

const
  NWINDOWS* = 8
  PHYS_REGS* = 136 # 8 globals + 8 * 16 window registers

  # PSR bit positions
  PSR_CWP_MASK* = 0x1F'u32
  PSR_ET* = 1'u32 shl 5
  PSR_PS* = 1'u32 shl 6
  PSR_S*  = 1'u32 shl 7
  PSR_ICC_SHIFT* = 20
  ICC_N* = 8'u32
  ICC_Z* = 4'u32
  ICC_V* = 2'u32
  ICC_C* = 1'u32

  # Trap Types (TT)
  TT_WINDOW_OVERFLOW*  = 0x05'u32
  TT_WINDOW_UNDERFLOW* = 0x06'u32
  TT_TAG_OVERFLOW*     = 0x0A'u32
  TT_ILLEGAL_INSN*     = 0x02'u32
  TT_DIV_ZERO*         = 0x2A'u32
  TT_TRAP_BASE*        = 0x80'u32

type
  RegFile* = object
    phys*: array[PHYS_REGS, uint32]
    psr*: uint32
    wim*: uint32
    tbr*: uint32
    y*: uint32
    winOverflowCount*: uint32
    winUnderflowCount*: uint32
    tagOverflowCount*: uint32

proc reset*(rf: var RegFile) =
  for i in 0..<PHYS_REGS:
    rf.phys[i] = 0'u32
  # CWP = 0, ET = 1, S = 1 (supervisor), PS = 1
  rf.psr = PSR_ET or PSR_S or PSR_PS
  # Window 1 marked invalid initially? Standard SPARC leaves 1 window as sentinel: WIM = 0x02 (window 1) or 0x80 (window 7).
  # With CWP = 0 and WIM = 0x02: SAVE decrements CWP (0 -> 7 -> 6 -> ... -> 1 -> OVERFLOW on entering 1!).
  # Let's use WIM = 0x02 so 6 nested SAVEs work before window 1 triggers overflow!
  rf.wim = 0x02'u32
  rf.tbr = 0'u32
  rf.y = 0'u32
  rf.winOverflowCount = 0'u32
  rf.winUnderflowCount = 0'u32
  rf.tagOverflowCount = 0'u32

proc cwp*(rf: RegFile): uint32 {.inline.} =
  rf.psr and 7'u32

proc setCwp*(rf: var RegFile, newCwp: uint32) {.inline.} =
  rf.psr = (rf.psr and not PSR_CWP_MASK) or (newCwp and 7'u32)

proc icc*(rf: RegFile): uint32 {.inline.} =
  (rf.psr shr PSR_ICC_SHIFT) and 0xF'u32

proc setIcc*(rf: var RegFile, flags: uint32) {.inline.} =
  rf.psr = (rf.psr and not (0xF'u32 shl PSR_ICC_SHIFT)) or ((flags and 0xF'u32) shl PSR_ICC_SHIFT)

proc physIndex(cwp: uint32, reg: uint32): int {.inline.} =
  let r = reg and 31'u32
  if r < 8'u32:
    return int(r)
  elif r < 24'u32:
    # %o0..%o7 (8..15) and %l0..%l7 (16..23) belong to current window `cwp`
    return 8 + int(cwp and 7'u32) * 16 + int(r - 8'u32)
  else:
    # %i0..%i7 (24..31) overlap with caller's %o0..%o7 in window `(cwp + 1) mod 8`
    let nextW = (cwp + 1'u32) and 7'u32
    return 8 + int(nextW) * 16 + int(r - 24'u32)

proc readReg*(rf: RegFile, reg: uint32): uint32 {.inline.} =
  if (reg and 31'u32) == 0'u32:
    return 0'u32
  rf.phys[physIndex(rf.cwp(), reg)]

proc writeReg*(rf: var RegFile, reg: uint32, val: uint32) {.inline.} =
  let r = reg and 31'u32
  if r == 0'u32:
    return
  rf.phys[physIndex(rf.cwp(), r)] = val

proc canSave*(rf: RegFile): bool {.inline.} =
  let nextCwp = (rf.cwp() - 1'u32) and 7'u32
  ((rf.wim shr nextCwp) and 1'u32) == 0'u32

proc canRestore*(rf: RegFile): bool {.inline.} =
  let prevCwp = (rf.cwp() + 1'u32) and 7'u32
  ((rf.wim shr prevCwp) and 1'u32) == 0'u32
