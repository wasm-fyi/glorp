{.push checks: off.}

import fe25519

type
  GeP2* = object
    X*, Y*, Z*: Fe

  GeP3* = object
    X*, Y*, Z*, T*: Fe

  GeP1P1* = object
    X*, Y*, Z*, T*: Fe

  GePrecomp* = object
    yplusx*, yminusx*, xy2d*: Fe

  GeCached* = object
    YplusX*, YminusX*, Z*, T2d*: Fe

var
  CurveD*: Fe
  CurveD2*: Fe
  CurveSqrtM1*: Fe
  BasePoint*: GeP3
  BaseTable*: array[32, array[8, GePrecomp]]
  BaseTable2*: array[8, GeCached]
  CurveInited = false

proc feFromSmall(h: var Fe, v: uint32) =
  var b: array[32, uint8]
  b[0] = uint8(v and 0xff'u32)
  b[1] = uint8((v shr 8) and 0xff'u32)
  b[2] = uint8((v shr 16) and 0xff'u32)
  b[3] = uint8((v shr 24) and 0xff'u32)
  feFromBytes(h, b)

proc geP2_0*(h: var GeP2) =
  fe0(h.X); fe1(h.Y); fe1(h.Z)

proc geP3_0*(h: var GeP3) =
  fe0(h.X); fe1(h.Y); fe1(h.Z); fe0(h.T)

proc gePrecomp0*(h: var GePrecomp) =
  fe1(h.yplusx); fe1(h.yminusx); fe0(h.xy2d)

proc geP3ToP2*(r: var GeP2, p: GeP3) {.inline.} =
  feCopy(r.X, p.X); feCopy(r.Y, p.Y); feCopy(r.Z, p.Z)

proc geP3ToCached*(r: var GeCached, p: GeP3) =
  feAdd(r.YplusX, p.Y, p.X)
  feSub(r.YminusX, p.Y, p.X)
  feCopy(r.Z, p.Z)
  feMul(r.T2d, p.T, CurveD2)

proc geP1P1ToP2*(r: var GeP2, p: GeP1P1) =
  feMul(r.X, p.X, p.T)
  feMul(r.Y, p.Y, p.Z)
  feMul(r.Z, p.Z, p.T)

proc geP1P1ToP3*(r: var GeP3, p: GeP1P1) =
  feMul(r.X, p.X, p.T)
  feMul(r.Y, p.Y, p.Z)
  feMul(r.Z, p.Z, p.T)
  feMul(r.T, p.X, p.Y)

proc geP2Dbl*(r: var GeP1P1, p: GeP2) =
  var t0: Fe
  feSq(r.X, p.X)
  feSq(r.Z, p.Y)
  feSq2(r.T, p.Z)
  feAdd(r.Y, p.X, p.Y)
  feSq(t0, r.Y)
  feAdd(r.Y, r.Z, r.X)
  feSub(r.Z, r.Z, r.X)
  feSub(r.X, t0, r.Y)
  feSub(r.T, r.T, r.Z)

proc geP3Dbl*(r: var GeP1P1, p: GeP3) {.inline.} =
  var q: GeP2
  geP3ToP2(q, p)
  geP2Dbl(r, q)

proc geAdd*(r: var GeP1P1, p: GeP3, q: GeCached) =
  var t0: Fe
  feAdd(r.X, p.Y, p.X)
  feSub(r.Y, p.Y, p.X)
  feMul(r.Z, r.X, q.YplusX)
  feMul(r.Y, r.Y, q.YminusX)
  feMul(r.T, q.T2d, p.T)
  feMul(r.X, p.Z, q.Z)
  feAdd(t0, r.X, r.X)
  feSub(r.X, r.Z, r.Y)
  feAdd(r.Y, r.Z, r.Y)
  feAdd(r.Z, t0, r.T)
  feSub(r.T, t0, r.T)

proc geSub*(r: var GeP1P1, p: GeP3, q: GeCached) =
  var t0: Fe
  feAdd(r.X, p.Y, p.X)
  feSub(r.Y, p.Y, p.X)
  feMul(r.Z, r.X, q.YminusX)
  feMul(r.Y, r.Y, q.YplusX)
  feMul(r.T, q.T2d, p.T)
  feMul(r.X, p.Z, q.Z)
  feAdd(t0, r.X, r.X)
  feSub(r.X, r.Z, r.Y)
  feAdd(r.Y, r.Z, r.Y)
  feSub(r.Z, t0, r.T)
  feAdd(r.T, t0, r.T)

proc geMadd*(r: var GeP1P1, p: GeP3, q: GePrecomp) =
  var t0: Fe
  feAdd(r.X, p.Y, p.X)
  feSub(r.Y, p.Y, p.X)
  feMul(r.Z, r.X, q.yplusx)
  feMul(r.Y, r.Y, q.yminusx)
  feMul(r.T, q.xy2d, p.T)
  feAdd(t0, p.Z, p.Z)
  feSub(r.X, r.Z, r.Y)
  feAdd(r.Y, r.Z, r.Y)
  feAdd(r.Z, t0, r.T)
  feSub(r.T, t0, r.T)

proc geMsub*(r: var GeP1P1, p: GeP3, q: GePrecomp) =
  var t0: Fe
  feAdd(r.X, p.Y, p.X)
  feSub(r.Y, p.Y, p.X)
  feMul(r.Z, r.X, q.yminusx)
  feMul(r.Y, r.Y, q.yplusx)
  feMul(r.T, q.xy2d, p.T)
  feAdd(t0, p.Z, p.Z)
  feSub(r.X, r.Z, r.Y)
  feAdd(r.Y, r.Z, r.Y)
  feSub(r.Z, t0, r.T)
  feAdd(r.T, t0, r.T)

proc geP3ToPrecomp(r: var GePrecomp, p: GeP3) =
  var zInv, x, y, xy: Fe
  feInvert(zInv, p.Z)
  feMul(x, p.X, zInv)
  feMul(y, p.Y, zInv)
  feAdd(r.yplusx, y, x)
  feSub(r.yminusx, y, x)
  feMul(xy, x, y)
  feMul(r.xy2d, xy, CurveD2)

proc geP3ToBytes*(s: var array[32, uint8], h: GeP3) =
  var recip, x, y: Fe
  feInvert(recip, h.Z)
  feMul(x, h.X, recip)
  feMul(y, h.Y, recip)
  feToBytes(s, y)
  s[31] = s[31] xor uint8(feIsNegative(x) shl 7)

proc geP2ToBytes*(s: var array[32, uint8], h: GeP2) =
  var recip, x, y: Fe
  feInvert(recip, h.Z)
  feMul(x, h.X, recip)
  feMul(y, h.Y, recip)
  feToBytes(s, y)
  s[31] = s[31] xor uint8(feIsNegative(x) shl 7)

proc geFromBytesNegateVartime*(h: var GeP3, s: openArray[uint8]): bool =
  var u, v, v3, vxx, check, v7: Fe
  feFromBytes(h.Y, s)
  fe1(h.Z)
  feSq(u, h.Y)
  feMul(v, u, CurveD)
  feSub(u, u, h.Z)       # u = y^2 - 1
  feAdd(v, v, h.Z)       # v = d * y^2 + 1

  feSq(v3, v)
  feMul(v3, v3, v)       # v3 = v^3
  feSq(h.X, v3)
  feMul(h.X, h.X, v)
  feMul(h.X, h.X, u)     # x = u * v^7

  fePow22523(h.X, h.X)   # x = (u * v^7)^((p-5)/8)
  feMul(h.X, h.X, v3)
  feMul(h.X, h.X, u)     # x = u * v^3 * (u * v^7)^((p-5)/8)

  feSq(vxx, h.X)
  feMul(vxx, vxx, v)
  feSub(check, vxx, u)   # vx^2 - u
  if feIsNonZero(check) != 0:
    feAdd(check, vxx, u) # vx^2 + u
    if feIsNonZero(check) != 0:
      return false
    feMul(h.X, h.X, CurveSqrtM1)

  if feIsNegative(h.X) == int(s[31] shr 7):
    # Note: if x == 0 and sign bit == 1, non-canonical -0 encoding: reject if s[31]>>7 == 1 and x == 0
    feNeg(h.X, h.X)

  if feIsNonZero(h.X) == 0 and (s[31] shr 7) == 1'u8:
    return false

  feMul(h.T, h.X, h.Y)
  discard v7
  true

proc initGe*() =
  if CurveInited:
    return
  CurveInited = true

  # Compute CurveD = -121665 / 121666 mod p
  var num, den, denInv: Fe
  feFromSmall(num, 121665'u32)
  feFromSmall(den, 121666'u32)
  feInvert(denInv, den)
  feMul(CurveD, num, denInv)
  feNeg(CurveD, CurveD)
  feAdd(CurveD2, CurveD, CurveD)

  # Compute CurveSqrtM1 = 2^((p-1)/4) mod p where (p-1)/4 = 2^253 - 5
  var two, acc: Fe
  feFromSmall(two, 2'u32)
  fe1(acc)
  for bit in countdown(252, 0):
    feSq(acc, acc)
    if bit != 2:
      feMul(acc, acc, two)
  feCopy(CurveSqrtM1, acc)

  # Compute BasePoint B: B_y = 4 / 5 mod p, B_x positive sqrt((B_y^2 - 1)/(d*B_y^2 + 1))
  var four, five, fiveInv, by, byBytes: Fe
  var byEnc: array[32, uint8]
  feFromSmall(four, 4'u32)
  feFromSmall(five, 5'u32)
  feInvert(fiveInv, five)
  feMul(by, four, fiveInv)
  feToBytes(byEnc, by)
  byEnc[31] = byEnc[31] and 0x7f'u8 # B_x is positive (LSB 0), so negate=false means after negate? Wait:
  # geFromBytesNegateVartime negates X to match negated point for verification;
  # let's decode with sign=0 (getting -B_x) then negate X to get +B_x!
  discard geFromBytesNegateVartime(BasePoint, byEnc)
  feNeg(BasePoint.X, BasePoint.X)
  feMul(BasePoint.T, BasePoint.X, BasePoint.Y)
  discard byBytes

  # Build BaseTable[32][8]: BaseTable[i][j] = (j+1) * 16^(2*i) * B
  var Bi = BasePoint
  for i in 0 ..< 32:
    var p = Bi
    for j in 0 ..< 8:
      geP3ToPrecomp(BaseTable[i][j], p)
      if j < 7:
        var cached: GeCached
        var r: GeP1P1
        geP3ToCached(cached, Bi)
        geAdd(r, p, cached)
        geP1P1ToP3(p, r)
    # Advance Bi = 16^2 * Bi = 256 * Bi (8 doublings)
    if i < 31:
      for _ in 0 ..< 8:
        var r: GeP1P1
        geP3Dbl(r, Bi)
        geP1P1ToP3(Bi, r)

  # Build BaseTable2[j] = (2*j + 1) * B for double-scalar multiplication
  var bCached: GeCached
  var b2: GeP3
  var b2Cached: GeCached
  var rTmp: GeP1P1
  geP3Dbl(rTmp, BasePoint)
  geP1P1ToP3(b2, rTmp)
  geP3ToCached(b2Cached, b2)
  geP3ToCached(BaseTable2[0], BasePoint)
  var curB = BasePoint
  for j in 1 ..< 8:
    geAdd(rTmp, curB, b2Cached)
    geP1P1ToP3(curB, rTmp)
    geP3ToCached(BaseTable2[j], curB)
  discard bCached

proc equalMask(b, c: uint8): uint32 {.inline.} =
  var x = uint32(b xor c)
  x = x - 1'u32
  x shr 31

proc negativeMask(b: int8): uint32 {.inline.} =
  uint32((uint64(int64(b)) shr 63) and 1'u64)

proc precompCmov(t: var GePrecomp, u: GePrecomp, b: uint32) {.inline.} =
  feCmov(t.yplusx, u.yplusx, b)
  feCmov(t.yminusx, u.yminusx, b)
  feCmov(t.xy2d, u.xy2d, b)

proc selectBaseComb(t: var GePrecomp, pos: int, b: int8) =
  var minusT: GePrecomp
  let bnegative = negativeMask(b)
  let babs = uint8(b - (( -int8(bnegative) ) and (b + b)))
  gePrecomp0(t)
  for k in 1 .. 8:
    precompCmov(t, BaseTable[pos][k - 1], equalMask(babs, uint8(k)))
  feCopy(minusT.yplusx, t.yminusx)
  feCopy(minusT.yminusx, t.yplusx)
  feNeg(minusT.xy2d, t.xy2d)
  precompCmov(t, minusT, bnegative)

proc geScalarmultBase*(h: var GeP3, a: openArray[uint8]) =
  initGe()
  var e: array[64, int8]
  for i in 0 ..< 32:
    e[2 * i] = int8(a[i] and 15'u8)
    e[2 * i + 1] = int8((a[i] shr 4) and 15'u8)

  var carry: int8 = 0
  for i in 0 ..< 63:
    e[i] += carry
    carry = (e[i] + 8) shr 4
    e[i] -= carry shl 4
  e[63] += carry

  geP3_0(h)
  var r: GeP1P1
  var t: GePrecomp
  var s: GeP2

  var i = 1
  while i < 64:
    selectBaseComb(t, i div 2, e[i])
    geMadd(r, h, t)
    geP1P1ToP3(h, r)
    i += 2

  geP3Dbl(r, h); geP1P1ToP2(s, r)
  geP2Dbl(r, s); geP1P1ToP2(s, r)
  geP2Dbl(r, s); geP1P1ToP2(s, r)
  geP2Dbl(r, s); geP1P1ToP3(h, r)

  i = 0
  while i < 64:
    selectBaseComb(t, i div 2, e[i])
    geMadd(r, h, t)
    geP1P1ToP3(h, r)
    i += 2

proc slide(r: var array[256, int8], a: openArray[uint8]) =
  for i in 0 ..< 256:
    r[i] = int8(1'u8 and (a[i shr 3] shr (i and 7)))
  for i in 0 ..< 256:
    if r[i] != 0:
      var b = 1
      while b <= 6 and i + b < 256:
        if r[i + b] != 0:
          if r[i] + (r[i + b] shl b) <= 15:
            r[i] += r[i + b] shl b
            r[i + b] = 0
          elif r[i] - (r[i + b] shl b) >= -15:
            r[i] -= r[i + b] shl b
            var k = i + b
            while k < 256:
              if r[k] == 0:
                r[k] = 1
                break
              r[k] = 0
              inc k
          else:
            break
        inc b

proc geDoubleScalarmultVartime*(r: var GeP2, a: openArray[uint8], A: GeP3, b: openArray[uint8]) =
  initGe()
  var aslide, bslide: array[256, int8]
  slide(aslide, a)
  slide(bslide, b)

  var Ai: array[8, GeCached]
  var A2: GeP3
  var t: GeP1P1
  var A2c: GeCached
  geP3ToCached(Ai[0], A)
  geP3Dbl(t, A)
  geP1P1ToP3(A2, t)
  geP3ToCached(A2c, A2)

  var curA = A
  for i in 1 ..< 8:
    geAdd(t, curA, A2c)
    geP1P1ToP3(curA, t)
    geP3ToCached(Ai[i], curA)

  geP2_0(r)
  var i = 255
  while i >= 0:
    if aslide[i] != 0 or bslide[i] != 0:
      break
    dec i

  while i >= 0:
    geP2Dbl(t, r)
    if aslide[i] > 0:
      var u: GeP3
      geP1P1ToP3(u, t)
      geAdd(t, u, Ai[aslide[i] div 2])
    elif aslide[i] < 0:
      var u: GeP3
      geP1P1ToP3(u, t)
      geSub(t, u, Ai[(-aslide[i]) div 2])

    if bslide[i] > 0:
      var u: GeP3
      geP1P1ToP3(u, t)
      geAdd(t, u, BaseTable2[bslide[i] div 2])
    elif bslide[i] < 0:
      var u: GeP3
      geP1P1ToP3(u, t)
      geSub(t, u, BaseTable2[(-bslide[i]) div 2])

    geP1P1ToP2(r, t)
    dec i
