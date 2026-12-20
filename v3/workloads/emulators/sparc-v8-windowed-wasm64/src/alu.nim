import regwin

proc sext*(val: uint32, bits: int): int32 {.inline.} =
  let sh = 32 - bits
  cast[int32](val shl sh) shr sh

proc calcIccAdd*(a: uint32, b: uint32, cin: uint32, res: uint32): uint32 {.inline.} =
  var flags = 0'u32
  let sA = (a shr 31) and 1'u32
  let sB = (b shr 31) and 1'u32
  let sR = (res shr 31) and 1'u32
  if sR != 0'u32: flags = flags or ICC_N
  if res == 0'u32: flags = flags or ICC_Z
  if (sA == sB) and (sR != sA): flags = flags or ICC_V
  let sum64 = uint64(a) + uint64(b) + uint64(cin)
  if (sum64 shr 32) != 0'u64: flags = flags or ICC_C
  flags

proc calcIccSub*(a: uint32, b: uint32, bin: uint32, res: uint32): uint32 {.inline.} =
  var flags = 0'u32
  let sA = (a shr 31) and 1'u32
  let sB = (b shr 31) and 1'u32
  let sR = (res shr 31) and 1'u32
  if sR != 0'u32: flags = flags or ICC_N
  if res == 0'u32: flags = flags or ICC_Z
  if (sA != sB) and (sR != sA): flags = flags or ICC_V
  if uint64(a) < uint64(b) + uint64(bin): flags = flags or ICC_C
  flags

proc calcIccLogic*(res: uint32): uint32 {.inline.} =
  var flags = 0'u32
  if (res and 0x80000000'u32) != 0'u32: flags = flags or ICC_N
  if res == 0'u32: flags = flags or ICC_Z
  flags

proc evalCond*(cond: uint32, icc: uint32): bool {.inline.} =
  let n = (icc and ICC_N) != 0'u32
  let z = (icc and ICC_Z) != 0'u32
  let v = (icc and ICC_V) != 0'u32
  let c = (icc and ICC_C) != 0'u32
  case cond and 0xF'u32
  of 0x0: false               # BN
  of 0x1: z                   # BE
  of 0x2: z or (n != v)       # BLE
  of 0x3: n != v              # BL
  of 0x4: c or z              # BLEU
  of 0x5: c                   # BCS
  of 0x6: n                   # BNEG
  of 0x7: v                   # BVS
  of 0x8: true                # BA
  of 0x9: not z               # BNE
  of 0xA: not (z or (n != v)) # BG
  of 0xB: n == v              # BGE
  of 0xC: not (c or z)        # BGU
  of 0xD: not c               # BCC
  of 0xE: not n               # BPOS
  of 0xF: not v               # BVC
  else: false
