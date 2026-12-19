# Ristretto255 (RFC 9496) + Curve25519 + Scalar25519 arithmetic mod L
# Links Monocypher for SHA-512 & scalar reduction helpers

type
  Fe25519* = array[5, uint64]
  GePoint* = object
    X*, Y*, Z*, T*: Fe25519
  Scalar* = array[32, uint8]
  RistrettoBytes* = array[32, uint8]

const
  LIMB51_MASK = (1'u64 shl 51) - 1'u64
  P_LIMBS: Fe25519 = [
    0x7ffffffffffed'u64, 0x7ffffffffffff'u64, 0x7ffffffffffff'u64,
    0x7ffffffffffff'u64, 0x7ffffffffffff'u64
  ]
  FE_D: Fe25519 = [
    0x34dca135978a3'u64, 0x1a8283b156ebd'u64, 0x5e7a26001c029'u64,
    0x739c663a03cbb'u64, 0x52036cee2b6ff'u64
  ]
  FE_SQRT_M1: Fe25519 = [
    0x61b274a0ea0b0'u64, 0x0d5a5fc8f189d'u64, 0x7ef5e9cbd0c60'u64,
    0x78595a6804c9e'u64, 0x2b8324804fc1d'u64
  ]
  FE_INVSQRT_A_MINUS_D: Fe25519 = [
    0x0fdaa805d40ea'u64, 0x2eb482e57d339'u64, 0x007610274bc58'u64,
    0x6510b613dc8ff'u64, 0x786c8905cfaff'u64
  ]
  FE_BX: Fe25519 = [
    0x62d608f25d51a'u64, 0x412a4b4f6592a'u64, 0x75b7171a4b31d'u64,
    0x1ff60527118fe'u64, 0x216936d3cd6e5'u64
  ]
  FE_BY: Fe25519 = [
    0x6666666666658'u64, 0x4cccccccccccc'u64, 0x1999999999999'u64,
    0x3333333333333'u64, 0x6666666666666'u64
  ]
  # Group order L in 32-byte little-endian
  SC_L*: Scalar = [
    237'u8, 211, 245, 92, 26, 99, 18, 88, 214, 156, 247, 162, 222, 249, 222, 20,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16
  ]

proc crypto_eddsa_reduce*(reduced: ptr uint8, expanded: ptr uint8) {.importc, header: "monocypher.h".}
proc crypto_eddsa_mul_add*(r, a, b, c: ptr uint8) {.importc, header: "monocypher.h".}

proc mul64(a, b: uint64): tuple[lo, hi: uint64] {.inline.} =
  let a0 = a and 0xFFFFFFFF'u64
  let a1 = a shr 32
  let b0 = b and 0xFFFFFFFF'u64
  let b1 = b shr 32
  let p00 = a0 * b0
  let p01 = a0 * b1
  let p10 = a1 * b0
  let p11 = a1 * b1
  let mid = (p00 shr 32) + (p01 and 0xFFFFFFFF'u64) + (p10 and 0xFFFFFFFF'u64)
  result.lo = (p00 and 0xFFFFFFFF'u64) or (mid shl 32)
  result.hi = p11 + (p01 shr 32) + (p10 shr 32) + (mid shr 32)

proc feZero*(): Fe25519 = [0'u64, 0, 0, 0, 0]
proc feOne*(): Fe25519 = [1'u64, 0, 0, 0, 0]

proc feCarry(a: var Fe25519) {.inline.} =
  var c = 0'u64
  for pass in 0 ..< 2:
    for i in 0 ..< 5:
      let v = a[i] + c
      a[i] = v and LIMB51_MASK
      c = v shr 51
    a[0] += c * 19'u64
    c = 0'u64

proc feCanon*(a: Fe25519): Fe25519 =
  result = a
  feCarry(result)
  var tmp: Fe25519
  var borrow = 0'u64
  for i in 0 ..< 5:
    let sub = P_LIMBS[i] + borrow
    if result[i] < sub:
      tmp[i] = (result[i] + (1'u64 shl 51)) - sub
      borrow = 1'u64
    else:
      tmp[i] = result[i] - sub
      borrow = 0'u64
  if borrow == 0'u64:
    result = tmp

proc feAdd*(a, b: Fe25519): Fe25519 =
  var c = 0'u64
  for i in 0 ..< 5:
    let v = a[i] + b[i] + c
    result[i] = v and LIMB51_MASK
    c = v shr 51
  result[0] += c * 19'u64
  result = feCanon(result)

proc feSub*(a, b: Fe25519): Fe25519 =
  var tmp: Fe25519
  for i in 0 ..< 5:
    tmp[i] = a[i] + (P_LIMBS[i] shl 2) - b[i]
  feCarry(tmp)
  result = feCanon(tmp)

proc feNeg*(a: Fe25519): Fe25519 =
  feSub(feZero(), a)

proc feMul*(a, b: Fe25519): Fe25519 =
  var accLo = [0'u64, 0, 0, 0, 0]
  var accHi = [0'u64, 0, 0, 0, 0]

  template addProd(k: int, x, y: uint64) =
    let p = mul64(x, y)
    let old = accLo[k]
    accLo[k] = old + p.lo
    let c = if accLo[k] < old: 1'u64 else: 0'u64
    accHi[k] += p.hi + c

  for i in 0 ..< 5:
    for j in 0 ..< 5:
      let k = i + j
      if k < 5:
        addProd(k, a[i], b[j])
      else:
        # 2^255 == 19 (mod p)
        let b19 = b[j] * 19'u64
        addProd(k - 5, a[i], b19)

  var carryLo = 0'u64
  var carryHi = 0'u64
  for i in 0 ..< 5:
    let lo0 = accLo[i] + carryLo
    let c0 = if lo0 < accLo[i]: 1'u64 else: 0'u64
    let hi0 = accHi[i] + carryHi + c0
    result[i] = lo0 and LIMB51_MASK
    # Shift (hi0, lo0) right by 51 bits
    carryLo = (lo0 shr 51) or (hi0 shl 13)
    carryHi = hi0 shr 51
  # Fold remaining carry * 19 into limb 0
  let p = mul64(carryLo, 19'u64)
  result[0] += p.lo
  let c1 = if result[0] < p.lo: 1'u64 else: 0'u64
  let rem = p.hi + carryHi * 19'u64 + c1
  result[1] += (result[0] shr 51) + (rem shl 13)
  result[0] = result[0] and LIMB51_MASK
  result = feCanon(result)

proc feSqr*(a: Fe25519): Fe25519 {.inline.} =
  feMul(a, a)

proc feEq*(a, b: Fe25519): bool =
  let ca = feCanon(a)
  let cb = feCanon(b)
  var diff = 0'u64
  for i in 0 ..< 5:
    diff = diff or (ca[i] xor cb[i])
  diff == 0'u64

proc feIsZero*(a: Fe25519): bool =
  let ca = feCanon(a)
  (ca[0] or ca[1] or ca[2] or ca[3] or ca[4]) == 0'u64

proc feIsNeg*(a: Fe25519): bool =
  let ca = feCanon(a)
  (ca[0] and 1'u64) == 1'u64

proc feSelect*(a, b: Fe25519, flag: bool): Fe25519 {.inline.} =
  if flag: a else: b

proc fePowP58(z: Fe25519): Fe25519 =
  # z^((p - 5) / 8) = z^(2^252 - 3)
  var t0 = feSqr(z)
  var t1 = feSqr(t0)
  t1 = feSqr(t1)
  t1 = feMul(z, t1)
  t0 = feMul(t0, t1)
  t0 = feSqr(t0)
  t0 = feMul(t1, t0)
  t1 = feSqr(t0)
  for _ in 1 ..< 5: t1 = feSqr(t1)
  t0 = feMul(t1, t0)
  t1 = feSqr(t0)
  for _ in 1 ..< 10: t1 = feSqr(t1)
  t1 = feMul(t1, t0)
  var t2 = feSqr(t1)
  for _ in 1 ..< 20: t2 = feSqr(t2)
  t1 = feMul(t2, t1)
  t1 = feSqr(t1)
  for _ in 1 ..< 10: t1 = feSqr(t1)
  t0 = feMul(t1, t0)
  t1 = feSqr(t0)
  for _ in 1 ..< 50: t1 = feSqr(t1)
  t1 = feMul(t1, t0)
  t2 = feSqr(t1)
  for _ in 1 ..< 100: t2 = feSqr(t2)
  t1 = feMul(t2, t1)
  t1 = feSqr(t1)
  for _ in 1 ..< 50: t1 = feSqr(t1)
  t0 = feMul(t1, t0)
  t0 = feSqr(t0)
  t0 = feSqr(t0)
  feMul(t0, z)

proc feSqrtRatioM1(u, v: Fe25519): tuple[r: Fe25519, ok: bool] =
  let v3 = feMul(feSqr(v), v)
  let v7 = feMul(feSqr(v3), v)
  let uv3 = feMul(u, v3)
  let uv7 = feMul(u, v7)
  var r = feMul(uv3, fePowP58(uv7))
  let check = feMul(v, feSqr(r))
  let negU = feNeg(u)
  let correctSign = feEq(check, u)
  let flippedSign = feEq(check, negU)
  let flippedSignI = feEq(check, feMul(negU, FE_SQRT_M1))
  if flippedSign or flippedSignI:
    r = feMul(r, FE_SQRT_M1)
  if feIsNeg(r):
    r = feNeg(r)
  result.r = r
  result.ok = correctSign or flippedSign

proc feToBytes*(a: Fe25519): array[32, uint8] =
  let c = feCanon(a)
  for i in 0 ..< 32:
    let bitPos = i * 8
    let limb = bitPos div 51
    let off = bitPos mod 51
    var v = (c[limb] shr off) and 0xff'u64
    if off > 43 and limb + 1 < 5:
      v = v or ((c[limb + 1] shl (51 - off)) and 0xff'u64)
    result[i] = uint8(v)

proc feFromBytes*(b: openArray[uint8]): tuple[fe: Fe25519, canonical: bool] =
  var tmp: Fe25519
  for i in 0 ..< 32:
    let bitPos = i * 8
    let limb = bitPos div 51
    let off = bitPos mod 51
    tmp[limb] = tmp[limb] or ((uint64(b[i]) shl off) and LIMB51_MASK)
    if off > 43 and limb + 1 < 5:
      tmp[limb + 1] = tmp[limb + 1] or (uint64(b[i]) shr (51 - off))
  let topMask = (b[31] and 0x80'u8) == 0'u8
  let c = feCanon(tmp)
  let cb = feToBytes(c)
  var eq = topMask
  for i in 0 ..< 32:
    if cb[i] != b[i]: eq = false
  result.fe = c
  result.canonical = eq

proc geIdentity*(): GePoint =
  GePoint(X: feZero(), Y: feOne(), Z: feOne(), T: feZero())

proc geBase*(): GePoint =
  GePoint(X: FE_BX, Y: FE_BY, Z: feOne(), T: feMul(FE_BX, FE_BY))

proc geAdd*(p, q: GePoint): GePoint =
  let a = feMul(feSub(p.Y, p.X), feSub(q.Y, q.X))
  let b = feMul(feAdd(p.Y, p.X), feAdd(q.Y, q.X))
  let c = feMul(feMul(p.T, q.T), feAdd(FE_D, FE_D))
  let d = feMul(p.Z, feAdd(q.Z, q.Z))
  let e = feSub(b, a)
  let f = feSub(d, c)
  let g = feAdd(d, c)
  let h = feAdd(b, a)
  GePoint(X: feMul(e, f), Y: feMul(g, h), Z: feMul(f, g), T: feMul(e, h))

proc geDouble*(p: GePoint): GePoint =
  let a = feSqr(p.X)
  let b = feSqr(p.Y)
  let c = feAdd(feSqr(p.Z), feSqr(p.Z))
  let d = feNeg(a)
  let e = feSub(feSub(feSqr(feAdd(p.X, p.Y)), a), b)
  let g = feAdd(d, b)
  let f = feSub(g, c)
  let h = feSub(d, b)
  GePoint(X: feMul(e, f), Y: feMul(g, h), Z: feMul(f, g), T: feMul(e, h))

proc geScalarMult*(p: GePoint, s: Scalar): GePoint =
  result = geIdentity()
  var base = p
  for i in 0 ..< 32:
    var b = s[i]
    for _ in 0 ..< 8:
      if (b and 1'u8) != 0'u8:
        result = geAdd(result, base)
      base = geDouble(base)
      b = b shr 1

proc geScalarMultBase*(s: Scalar): GePoint =
  geScalarMult(geBase(), s)

proc ristrettoEncode*(p: GePoint): RistrettoBytes =
  let u1 = feMul(feAdd(p.Z, p.Y), feSub(p.Z, p.Y))
  let u2 = feMul(p.X, p.Y)
  let (invsqrt, _) = feSqrtRatioM1(feOne(), feMul(u1, feSqr(u2)))
  let den1 = feMul(invsqrt, u1)
  let den2 = feMul(invsqrt, u2)
  let zInv = feMul(feMul(den1, den2), p.T)
  let ix = feMul(p.X, FE_SQRT_M1)
  let iy = feMul(p.Y, FE_SQRT_M1)
  let enchanted = feMul(den1, FE_INVSQRT_A_MINUS_D)
  let rotate = feIsNeg(feMul(p.T, zInv))
  let x = feSelect(iy, p.X, rotate)
  var y = feSelect(ix, p.Y, rotate)
  let z = p.Z
  let denInv = feSelect(enchanted, den2, rotate)
  if feIsNeg(feMul(x, zInv)):
    y = feNeg(y)
  var s = feMul(feSub(z, y), denInv)
  if feIsNeg(s):
    s = feNeg(s)
  feToBytes(s)

proc ristrettoDecode*(bytes: RistrettoBytes): tuple[pt: GePoint, ok: bool] =
  let (s, canon) = feFromBytes(bytes)
  if not canon or feIsNeg(s):
    return (geIdentity(), false)
  let ss = feSqr(s)
  let u1 = feSub(feOne(), ss)
  let u2 = feAdd(feOne(), ss)
  let u2Sqr = feSqr(u2)
  let v = feSub(feNeg(feMul(FE_D, feSqr(u1))), u2Sqr)
  let (invsqrt, ok) = feSqrtRatioM1(feOne(), feMul(v, u2Sqr))
  let denX = feMul(invsqrt, u2)
  let denY = feMul(feMul(invsqrt, denX), v)
  var x = feMul(feAdd(s, s), denX)
  if feIsNeg(x):
    x = feNeg(x)
  let y = feMul(u1, denY)
  let t = feMul(x, y)
  if (not ok) or feIsNeg(t) or feIsZero(y):
    return (geIdentity(), false)
  (GePoint(X: x, Y: y, Z: feOne(), T: t), true)

proc ristrettoEquals*(p, q: GePoint): bool =
  let lhs1 = feMul(p.X, q.Y)
  let rhs1 = feMul(p.Y, q.X)
  let lhs2 = feMul(p.Y, q.Y)
  let rhs2 = feMul(p.X, q.X)
  feEq(lhs1, rhs1) or feEq(lhs2, rhs2)

# Scalar arithmetic mod L
proc scReduce64*(in64: openArray[uint8]): Scalar =
  var exp: array[64, uint8]
  for i in 0 ..< 64: exp[i] = in64[i]
  crypto_eddsa_reduce(addr result[0], addr exp[0])

proc scMulAdd*(a, b, c: Scalar): Scalar =
  var aa = a
  var bb = b
  var cc = c
  crypto_eddsa_mul_add(addr result[0], addr aa[0], addr bb[0], addr cc[0])

proc scAdd*(a, b: Scalar): Scalar =
  var one: Scalar
  one[0] = 1'u8
  scMulAdd(a, one, b)

proc scMul*(a, b: Scalar): Scalar =
  var zero: Scalar
  scMulAdd(a, b, zero)

proc scSub*(a, b: Scalar): Scalar =
  # (a - b) mod L = a + (L - b) mod L
  var negB: Scalar
  var borrow = 0'i32
  for i in 0 ..< 32:
    let diff = int32(SC_L[i]) - int32(b[i]) - borrow
    if diff < 0:
      negB[i] = uint8(diff + 256)
      borrow = 1
    else:
      negB[i] = uint8(diff)
      borrow = 0
  scAdd(a, negB)

proc scFromUint*(v: uint32): Scalar =
  result[0] = uint8(v and 0xff'u32)
  result[1] = uint8((v shr 8) and 0xff'u32)
  result[2] = uint8((v shr 16) and 0xff'u32)
  result[3] = uint8((v shr 24) and 0xff'u32)

proc scInv*(a: Scalar): Scalar =
  # Fermat's little theorem: a^(L - 2) mod L
  var lm2 = SC_L
  lm2[0] = lm2[0] - 2'u8 # SC_L[0] = 237 >= 2
  var res: Scalar
  res[0] = 1'u8
  var base = a
  for i in 0 ..< 32:
    var b = lm2[i]
    for _ in 0 ..< 8:
      if (b and 1'u8) != 0'u8:
        res = scMul(res, base)
      base = scMul(base, base)
      b = b shr 1
  result = res
