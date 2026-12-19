{.push checks: off.}

type
  Scalar* = array[4, uint64] # little-endian 4x64-bit limbs mod n
  GlvSplit* {.importc: "GlvSplitRes", header: "fe_simd.h", bycopy.} = object
    k1_lo*: uint64
    k1_hi*: uint64
    k2_lo*: uint64
    k2_hi*: uint64
    neg1*: uint32
    neg2*: uint32

const
  N_LIMBS*: Scalar = [
    0xBFD25E8CD0364141'u64,
    0xBAAEDCE6AF48A03B'u64,
    0xFFFFFFFFFFFFFFFE'u64,
    0xFFFFFFFFFFFFFFFF'u64
  ]

proc mul_256x256_512(out8: ptr uint64, a4: ptr uint64, b4: ptr uint64) {.importc, header: "fe_simd.h".}
proc sc_glv_split_c(k4: ptr uint64): GlvSplit {.importc, header: "fe_simd.h".}

proc scZero*(): Scalar {.inline.} =
  [0'u64, 0'u64, 0'u64, 0'u64]

proc scOne*(): Scalar {.inline.} =
  [1'u64, 0'u64, 0'u64, 0'u64]

proc scIsZero*(a: Scalar): bool {.inline.} =
  return (a[0] or a[1] or a[2] or a[3]) == 0

proc scGteN*(a: Scalar): bool =
  for i in countdown(3, 0):
    if a[i] > N_LIMBS[i]: return true
    if a[i] < N_LIMBS[i]: return false
  return true

proc scSubN*(a: var Scalar) =
  var br = 0'u64
  for i in 0..3:
    let ai = a[i]
    let ni = N_LIMBS[i]
    let d1 = ai - ni
    let b1 = if ai < ni: 1'u64 else: 0'u64
    let d2 = d1 - br
    let b2 = if d1 < br: 1'u64 else: 0'u64
    a[i] = d2
    br = b1 or b2

proc scAdd*(a, b: Scalar): Scalar =
  var r: Scalar
  var c = 0'u64
  for i in 0..3:
    let s1 = a[i] + b[i]
    let c1 = if s1 < a[i]: 1'u64 else: 0'u64
    let s2 = s1 + c
    let c2 = if s2 < s1: 1'u64 else: 0'u64
    r[i] = s2
    c = c1 or c2
  if c != 0 or scGteN(r):
    scSubN(r)
  return r

proc scNeg*(a: Scalar): Scalar =
  if scIsZero(a): return scZero()
  var r: Scalar
  var br = 0'u64
  for i in 0..3:
    let ni = N_LIMBS[i]
    let ai = a[i]
    let d1 = ni - ai
    let b1 = if ni < ai: 1'u64 else: 0'u64
    let d2 = d1 - br
    let b2 = if d1 < br: 1'u64 else: 0'u64
    r[i] = d2
    br = b1 or b2
  return r

proc scSub*(a, b: Scalar): Scalar {.inline.} =
  return scAdd(a, scNeg(b))

proc scFromBytesBe*(b: array[32, uint8], strictLtN: var bool): Scalar =
  var r: Scalar
  for i in 0..3:
    let off = (3 - i) * 8
    var w = 0'u64
    for j in 0..7:
      w = (w shl 8) or uint64(b[off + j])
    r[i] = w
  strictLtN = not scGteN(r)
  if scGteN(r):
    scSubN(r)
  return r

proc scReduceBytesBe*(b: array[32, uint8]): Scalar =
  var dummy: bool
  return scFromBytesBe(b, dummy)

proc scToBytesBe*(a: Scalar): array[32, uint8] =
  var outb: array[32, uint8]
  for i in 0..3:
    let off = (3 - i) * 8
    let w = a[i]
    for j in 0..7:
      outb[off + j] = uint8((w shr (56 - 8 * j)) and 0xff'u64)
  return outb

# Scalar multiply mod n using 256-bit double-and-add (or 4-bit window)
proc scMul*(a, b: Scalar): Scalar =
  var tbl: array[16, Scalar]
  tbl[0] = scZero()
  tbl[1] = a
  if scGteN(tbl[1]): scSubN(tbl[1])
  for i in 2..15:
    tbl[i] = scAdd(tbl[i - 1], tbl[1])
  var acc = scZero()
  for i in countdown(3, 0):
    let w = b[i]
    for nib in countdown(15, 0):
      for _ in 0..3: acc = scAdd(acc, acc)
      let d = int((w shr (nib * 4)) and 0xF'u64)
      if d != 0:
        acc = scAdd(acc, tbl[d])
  return acc

proc scGlvSplit*(k: Scalar): GlvSplit {.inline.} =
  var tk = k
  return sc_glv_split_c(addr tk[0])
