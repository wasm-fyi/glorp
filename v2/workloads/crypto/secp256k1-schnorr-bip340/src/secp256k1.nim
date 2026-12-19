{.push checks: off.}

import fe5x52, scalar

type
  PointJac* = object
    x*: Fe
    y*: Fe
    z*: Fe

const
  GX_LIMBS*: Fe = [
    0x2815b16f81798'u64, 0xdb2dce28d959f'u64, 0xe870b07029bfc'u64,
    0xbbac55a06295c'u64, 0x79be667ef9dc'u64
  ]
  GY_LIMBS*: Fe = [
    0x7d08ffb10d4b8'u64, 0x48a68554199c4'u64, 0xe1108a8fd17b4'u64,
    0xc4655da4fbfc0'u64, 0x483ada7726a3'u64
  ]

proc ptInfinity*(): PointJac {.inline.} =
  PointJac(x: feOne(), y: feOne(), z: feZero())

proc ptIsInfinity*(p: PointJac): bool {.inline.} =
  feIsZero(p.z)

proc ptGenerator*(): PointJac {.inline.} =
  PointJac(x: GX_LIMBS, y: GY_LIMBS, z: feOne())

proc ptNeg*(p: PointJac): PointJac {.inline.} =
  PointJac(x: p.x, y: feNeg(p.y), z: p.z)

## secp256k1 GLV endomorphism phi(x, y, z) = (beta * x, y, z).
proc ptEndo*(p: PointJac): PointJac {.inline.} =
  PointJac(x: feMul(p.x, BETA_LIMBS), y: p.y, z: p.z)

## Jacobian point doubling for a = 0 (secp256k1):
## M = 3*X^2, S = 4*X*Y^2, X3 = M^2 - 2*S, Y3 = M*(S - X3) - 8*Y^4, Z3 = 2*Y*Z
proc ptDouble*(p: PointJac): PointJac =
  if ptIsInfinity(p) or feIsZero(p.y):
    return ptInfinity()
  let xx = feSqr(p.x)
  let yy = feSqr(p.y)
  let yyyy = feSqr(yy)
  let s = feMulInt(feMul(p.x, yy), 4'u64)
  let m = feMulInt(xx, 3'u64)
  let x3 = feSub(feSqr(m), feMulInt(s, 2'u64))
  let y3 = feSub(feMul(m, feSub(s, x3)), feMulInt(yyyy, 8'u64))
  let z3 = feMulInt(feMul(p.y, p.z), 2'u64)
  return PointJac(x: x3, y: y3, z: z3)

## Complete Jacobian point addition: p + q
proc ptAdd*(p, q: PointJac): PointJac =
  if ptIsInfinity(p): return q
  if ptIsInfinity(q): return p

  let z1z1 = feSqr(p.z)
  let z2z2 = feSqr(q.z)
  let u1 = feMul(p.x, z2z2)
  let u2 = feMul(q.x, z1z1)
  let s1 = feMul(p.y, feMul(q.z, z2z2))
  let s2 = feMul(q.y, feMul(p.z, z1z1))

  if feEq(u1, u2):
    if feEq(s1, s2):
      return ptDouble(p)
    return ptInfinity()

  let h = feSub(u2, u1)
  let hh = feSqr(h)
  let hhh = feMul(h, hh)
  let r = feSub(s2, s1)
  let v = feMul(u1, hh)
  let x3 = feSub(feSub(feSqr(r), hhh), feMulInt(v, 2'u64))
  let y3 = feSub(feMul(r, feSub(v, x3)), feMul(s1, hhh))
  let z3 = feMul(feMul(p.z, q.z), h)
  return PointJac(x: x3, y: y3, z: z3)

proc ptToAffine*(p: PointJac, xOut, yOut: var Fe): bool =
  if ptIsInfinity(p): return false
  let zi = feInv(p.z)
  let zi2 = feSqr(zi)
  let zi3 = feMul(zi2, zi)
  xOut = feMul(p.x, zi2)
  yOut = feMul(p.y, zi3)
  return true

proc ptLiftX*(xBytes: array[32, uint8], outPt: var PointJac): bool =
  var validX = false
  let x = feFromBytes(xBytes, validX)
  if not validX: return false
  let rhs = feAdd(feMul(feSqr(x), x), [7'u64, 0, 0, 0, 0])
  var okSqrt = false
  var y = feSqrt(rhs, okSqrt)
  if not okSqrt: return false
  if feIsOdd(y):
    y = feNeg(y)
  outPt = PointJac(x: x, y: y, z: feOne())
  return true

## GLV split-scalar Straus 4-bit windowed multi-scalar multiplication:
## Computes sum_{i=0..<count} scalars[i] * points[i] in 32 interleaved 4-bit windows (128 bits!).
const MAX_MSM_BASES* = 16

proc strausGlvMsm*(scalars: openArray[Scalar], points: openArray[PointJac]): PointJac =
  let count = scalars.len
  # Split each scalar k_i into (k1, k2) < 2^128 with base points (±P_i, ±phi(P_i)).
  var u128: array[MAX_MSM_BASES * 2, array[2, uint64]]
  var tbl: array[MAX_MSM_BASES * 2, array[16, PointJac]]

  for i in 0..<count:
    let sp = scGlvSplit(scalars[i])
    let pBase = if sp.neg1 != 0: ptNeg(points[i]) else: points[i]
    var pEndo = ptEndo(points[i])
    if sp.neg2 != 0: pEndo = ptNeg(pEndo)

    let idx1 = i * 2
    let idx2 = i * 2 + 1
    u128[idx1] = [sp.k1_lo, sp.k1_hi]
    u128[idx2] = [sp.k2_lo, sp.k2_hi]

    tbl[idx1][0] = ptInfinity()
    tbl[idx1][1] = pBase
    tbl[idx2][0] = ptInfinity()
    tbl[idx2][1] = pEndo
    for w in 2..15:
      tbl[idx1][w] = ptAdd(tbl[idx1][w - 1], pBase)
      tbl[idx2][w] = ptAdd(tbl[idx2][w - 1], pEndo)

  let totalBases = count * 2
  var acc = ptInfinity()
  # 32 nibbles covering 128 bits from MSB (nibble 31) down to LSB (nibble 0)
  for nib in countdown(31, 0):
    if nib < 31:
      for _ in 0..3:
        acc = ptDouble(acc)
    let limbIdx = nib shr 4
    let shift = (nib and 15) * 4
    for j in 0..<totalBases:
      let d = int((u128[j][limbIdx] shr shift) and 0xF'u64)
      if d != 0:
        acc = ptAdd(acc, tbl[j][d])
  return acc

proc ptScalarMulGlv*(k: Scalar, p: PointJac): PointJac =
  let sc = [k]
  let pt = [p]
  return strausGlvMsm(sc, pt)
