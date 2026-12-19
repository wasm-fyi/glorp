{.push checks: off.}

type
  Fe* = array[5, uint64]

const
  M52* = (1'u64 shl 52) - 1'u64
  M48* = (1'u64 shl 48) - 1'u64
  P_LIMBS*: Fe = [
    0xffffefffffc2f'u64,
    0xfffffffffffff'u64,
    0xfffffffffffff'u64,
    0xfffffffffffff'u64,
    0xffffffffffff'u64
  ]
  BETA_LIMBS*: Fe = [
    0x96c28719501ee'u64,
    0x7512f58995c13'u64,
    0xc3434e99cf049'u64,
    0x7106e64479ea'u64,
    0x7ae96a2b657c'u64
  ]

proc fe_5x52_mul(r: ptr uint64, a: ptr uint64, b: ptr uint64) {.importc, header: "fe_simd.h".}
proc fe_5x52_sqr(r: ptr uint64, a: ptr uint64) {.importc, header: "fe_simd.h".}
proc simd_cmov64*(dst: ptr uint64, src: ptr uint64, flag: uint32, count: uint32) {.importc, header: "fe_simd.h".}

proc feZero*(): Fe {.inline.} =
  [0'u64, 0'u64, 0'u64, 0'u64, 0'u64]

proc feOne*(): Fe {.inline.} =
  [1'u64, 0'u64, 0'u64, 0'u64, 0'u64]

proc feNormalize*(r: var Fe) =
  var t0 = r[0]
  var t1 = r[1]
  var t2 = r[2]
  var t3 = r[3]
  var t4 = r[4]

  var c = t0 shr 52; t0 = t0 and M52; t1 += c
  c = t1 shr 52; t1 = t1 and M52; t2 += c
  c = t2 shr 52; t2 = t2 and M52; t3 += c
  c = t3 shr 52; t3 = t3 and M52; t4 += c
  c = t4 shr 48; t4 = t4 and M48

  t0 += c * 0x1000003d1'u64
  c = t0 shr 52; t0 = t0 and M52; t1 += c
  c = t1 shr 52; t1 = t1 and M52; t2 += c
  c = t2 shr 52; t2 = t2 and M52; t3 += c
  c = t3 shr 52; t3 = t3 and M52; t4 += c

  # Check if t >= P (i.e. t + 0x1000003d1 >= 2^256)
  var u0 = t0 + 0x1000003d1'u64
  var m = u0 shr 52; u0 = u0 and M52
  var u1 = t1 + m; m = u1 shr 52; u1 = u1 and M52
  var u2 = t2 + m; m = u2 shr 52; u2 = u2 and M52
  var u3 = t3 + m; m = u3 shr 52; u3 = u3 and M52
  var u4 = t4 + m
  let overflow = uint32((u4 shr 48) and 1'u64)
  u4 = u4 and M48

  r = [t0, t1, t2, t3, t4]
  var u = [u0, u1, u2, u3, u4]
  simd_cmov64(addr r[0], addr u[0], overflow, 5)

proc feIsZero*(a: Fe): bool =
  var t = a
  feNormalize(t)
  return (t[0] or t[1] or t[2] or t[3] or t[4]) == 0

proc feEq*(a, b: Fe): bool =
  var ta = a
  var tb = b
  feNormalize(ta)
  feNormalize(tb)
  return ((ta[0] xor tb[0]) or (ta[1] xor tb[1]) or (ta[2] xor tb[2]) or
          (ta[3] xor tb[3]) or (ta[4] xor tb[4])) == 0

proc feAdd*(a, b: Fe): Fe =
  var r: Fe
  for i in 0..4:
    r[i] = a[i] + b[i]
  feNormalize(r)
  return r

proc feNeg*(a: Fe): Fe =
  var t = a
  feNormalize(t)
  if (t[0] or t[1] or t[2] or t[3] or t[4]) == 0:
    return feZero()
  var r: Fe
  var borrow = 0'i64
  for i in 0..4:
    let d = int64(P_LIMBS[i]) - int64(t[i]) - borrow
    let mask = if i < 4: int64(M52) else: int64(M48)
    let bits = if i < 4: 52 else: 48
    if d < 0:
      r[i] = uint64(d + (1'i64 shl bits)) and uint64(mask)
      borrow = 1
    else:
      r[i] = uint64(d) and uint64(mask)
      borrow = 0
  return r

proc feSub*(a, b: Fe): Fe {.inline.} =
  return feAdd(a, feNeg(b))

proc feMul*(a, b: Fe): Fe {.inline.} =
  var ta = a
  var tb = b
  var r: Fe
  fe_5x52_mul(addr r[0], addr ta[0], addr tb[0])
  feNormalize(r)
  return r

proc feSqr*(a: Fe): Fe {.inline.} =
  var ta = a
  var r: Fe
  fe_5x52_sqr(addr r[0], addr ta[0])
  feNormalize(r)
  return r

proc feMulInt*(a: Fe, k: uint64): Fe =
  var r: Fe
  for i in 0..4:
    r[i] = a[i] * k
  feNormalize(r)
  return r

proc feToBytes*(a: Fe): array[32, uint8] =
  var t = a
  feNormalize(t)
  var outb: array[32, uint8]
  # Little-endian 256-bit -> big-endian 32 bytes
  # t0[0..51], t1[52..103], t2[104..155], t3[156..207], t4[208..255]
  var bytesLe: array[32, uint8]
  for i in 0..31:
    let bitPos = i * 8
    let limbIdx = bitPos div 52
    let shift = bitPos mod 52
    var v = t[limbIdx] shr shift
    if shift > 44 and limbIdx < 4:
      v = v or (t[limbIdx + 1] shl (52 - shift))
    bytesLe[i] = uint8(v and 0xff'u64)
  for i in 0..31:
    outb[i] = bytesLe[31 - i]
  return outb

proc feFromBytes*(b: array[32, uint8], valid: var bool): Fe =
  var bytesLe: array[32, uint8]
  for i in 0..31:
    bytesLe[i] = b[31 - i]
  var r: Fe
  for limbIdx in 0..4:
    r[limbIdx] = 0
  for i in 0..31:
    let bitPos = i * 8
    let limbIdx = bitPos div 52
    let shift = bitPos mod 52
    let v = uint64(bytesLe[i])
    r[limbIdx] = r[limbIdx] or ((v shl shift) and (if limbIdx < 4: M52 else: M48))
    if shift > 44 and limbIdx < 4:
      r[limbIdx + 1] = r[limbIdx + 1] or (v shr (52 - shift))
  # Check strictly < P
  var check = r
  feNormalize(check)
  valid = ((check[0] xor r[0]) or (check[1] xor r[1]) or (check[2] xor r[2]) or
           (check[3] xor r[3]) or (check[4] xor r[4])) == 0
  return check

proc feIsOdd*(a: Fe): bool =
  var t = a
  feNormalize(t)
  return (t[0] and 1'u64) != 0

proc fePow*(base: Fe, expBe: array[32, uint8]): Fe =
  var tbl: array[16, Fe]
  tbl[0] = feOne()
  tbl[1] = base
  for i in 2..15:
    tbl[i] = feMul(tbl[i - 1], base)
  var acc = feOne()
  for bIdx in 0..31:
    let byt = expBe[bIdx]
    let hi = int((byt shr 4) and 0xF)
    let lo = int(byt and 0xF)
    for _ in 0..3: acc = feSqr(acc)
    if hi != 0: acc = feMul(acc, tbl[hi])
    for _ in 0..3: acc = feSqr(acc)
    if lo != 0: acc = feMul(acc, tbl[lo])
  return acc

proc feInv*(a: Fe): Fe =
  const expPMinus2: array[32, uint8] = [
    0xff'u8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xfe, 0xff, 0xff, 0xfc, 0x2d
  ]
  return fePow(a, expPMinus2)

proc feSqrt*(a: Fe, ok: var bool): Fe =
  const expSqrt: array[32, uint8] = [
    0x3f'u8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
    0xff, 0xff, 0xff, 0xff, 0xbf, 0xff, 0xff, 0x0c
  ]
  let r = fePow(a, expSqrt)
  ok = feEq(feSqr(r), a)
  return r
