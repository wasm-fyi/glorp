{.push checks: off.}

import std/math

const
  PI_F* = 3.14159265358979323846'f32
  TWO_PI_F* = 6.28318530717958647692'f32
  HALF_PI_F* = 1.57079632679489661923'f32

  RS_LUT_XY* = 16
  RS_LUT_TH* = 12
  RS_LUT_RANGE* = 12.0'f32 # [-6m, +6m] normalized by turning radius

type
  SteerKind* = enum
    skLeft, skStraight, skRight

  RsPath* = object
    segs*: array[5, float32]     # signed arc lengths (normalized by R_min)
    steers*: array[5, SteerKind]
    count*: int32
    totalLen*: float32

proc mod2Pi*(x: float32): float32 {.inline.} =
  var v = x
  while v < 0.0'f32:
    v += TWO_PI_F
  while v >= TWO_PI_F:
    v -= TWO_PI_F
  return v

proc wrapPi*(x: float32): float32 {.inline.} =
  var v = x
  while v > PI_F:
    v -= TWO_PI_F
  while v < -PI_F:
    v += TWO_PI_F
  return v

proc atan2F*(y, x: float32): float32 {.inline.} =
  if x == 0.0'f32 and y == 0.0'f32: return 0.0'f32
  let ax = abs(x)
  let ay = abs(y)
  let mn = if ax < ay: ax else: ay
  let mx = if ax > ay: ax else: ay
  let a = mn / mx
  let s = a * a
  var r = ((-0.0464964749'f32 * s + 0.15931422'f32) * s - 0.327622764'f32) * s * a + a
  if ay > ax: r = HALF_PI_F - r
  if x < 0.0'f32: r = PI_F - r
  if y < 0.0'f32: r = -r
  return r

proc atanF*(x: float32): float32 {.inline.} =
  return atan2F(x, 1.0'f32)

proc tanF*(x: float32): float32 {.inline.} =
  let c = cos(x)
  if abs(c) < 1e-6'f32:
    return if sin(x) >= 0.0'f32: 1e6'f32 else: -1e6'f32
  return sin(x) / c

proc acosF*(x: float32): float32 {.inline.} =
  let xc = clamp(x, -1.0'f32, 1.0'f32)
  return atan2F(sqrt(max(0.0'f32, 1.0'f32 - xc * xc)), xc)

proc polar(x, y: float32): tuple[r, theta: float32] {.inline.} =
  let r = sqrt(x * x + y * y)
  let th = atan2F(y, x)
  return (r, th)

proc updateBest(best: var RsPath, t, u, v, w, x: float32,
                s0, s1, s2, s3, s4: SteerKind, n: int32) =
  let l = abs(t) + abs(u) + abs(v) + abs(w) + abs(x)
  if l < best.totalLen:
    best.totalLen = l
    best.segs[0] = t
    best.segs[1] = u
    best.segs[2] = v
    best.segs[3] = w
    best.segs[4] = x
    best.steers[0] = s0
    best.steers[1] = s1
    best.steers[2] = s2
    best.steers[3] = s3
    best.steers[4] = s4
    best.count = n

# CSC family (LSL, LSR) + reflections
proc tryCSC(x, y, phi: float32, best: var RsPath, flipTime, reflectY: bool) =
  var tx = x
  var ty = y
  var tp = phi
  if flipTime:
    tx = x * cos(phi) + y * sin(phi)
    ty = x * sin(phi) - y * cos(phi)
    tp = -phi
  if reflectY:
    ty = -ty
    tp = -tp

  let s0 = if reflectY: skRight else: skLeft
  let s2_same = s0
  let s2_opp = if reflectY: skLeft else: skRight
  let signT: float32 = if flipTime: -1.0'f32 else: 1.0'f32

  # LSL
  block:
    let (u, t) = polar(tx - sin(tp), ty - 1.0'f32 + cos(tp))
    let tt = mod2Pi(t)
    let vv = mod2Pi(tp - tt)
    if tt <= PI_F and vv <= PI_F:
      updateBest(best, signT * tt, signT * u, signT * vv, 0, 0,
                 s0, skStraight, s2_same, skStraight, skStraight, 3)

  # LSR
  block:
    let (p1, t1) = polar(tx + sin(tp), ty - 1.0'f32 - cos(tp))
    let p2 = p1 * p1
    if p2 >= 4.0'f32:
      let u = sqrt(p2 - 4.0'f32)
      let theta = atan2F(2.0'f32, u)
      let tt = mod2Pi(t1 + theta)
      let vv = mod2Pi(tt - tp)
      if tt <= PI_F and vv <= PI_F:
        updateBest(best, signT * tt, signT * u, signT * vv, 0, 0,
                   s0, skStraight, s2_opp, skStraight, skStraight, 3)

# CCC family (LRL, RLR with forward/reverse reversals)
proc tryCCC(x, y, phi: float32, best: var RsPath, flipTime, reflectY: bool) =
  var tx = x
  var ty = y
  var tp = phi
  if flipTime:
    tx = x * cos(phi) + y * sin(phi)
    ty = x * sin(phi) - y * cos(phi)
    tp = -phi
  if reflectY:
    ty = -ty
    tp = -tp

  let s0 = if reflectY: skRight else: skLeft
  let s1 = if reflectY: skLeft else: skRight
  let signT: float32 = if flipTime: -1.0'f32 else: 1.0'f32

  let xi = tx - sin(tp)
  let eta = ty - 1.0'f32 + cos(tp)
  let (u1, theta) = polar(xi, eta)
  if u1 <= 4.0'f32:
    let A = acosF(0.25'f32 * u1)
    let t = mod2Pi(HALF_PI_F - theta + A)
    let u = mod2Pi(PI_F - 2.0'f32 * A)
    let v = mod2Pi(tp - t + u)
    # Forward-backward-forward or reverse-forward-reverse L+R-L+
    let ts = wrapPi(t)
    let us = -abs(wrapPi(u))
    let vs = wrapPi(v)
    updateBest(best, signT * ts, signT * us, signT * vs, 0, 0,
               s0, s1, s0, skStraight, skStraight, 3)

proc solveReedsShepp*(dx, dy, dphi, rMin: float32): RsPath =
  let x = dx / rMin
  let y = dy / rMin
  let phi = wrapPi(dphi)

  var best: RsPath
  best.totalLen = 1e9'f32
  best.count = 0

  for ft in [false, true]:
    for ry in [false, true]:
      tryCSC(x, y, phi, best, ft, ry)
      tryCCC(x, y, phi, best, ft, ry)

  # Convert back to physical meters
  best.totalLen *= rMin
  for i in 0 ..< best.count:
    best.segs[i] *= rMin
  return best

proc evalRsPose*(startX, startY, startTh, rMin: float32, path: RsPath, distTarget: float32): tuple[x, y, th: float32, rev: bool] =
  var x = startX
  var y = startY
  var th = startTh
  var rem = distTarget
  var lastRev = false

  for i in 0 ..< path.count:
    let seg = path.segs[i]
    let segAbs = abs(seg)
    if segAbs < 1e-5'f32:
      continue
    let dirSign: float32 = if seg >= 0.0'f32: 1.0'f32 else: -1.0'f32
    lastRev = seg < 0.0'f32
    let step = if rem < segAbs: rem else: segAbs

    case path.steers[i]
    of skStraight:
      x += dirSign * step * cos(th)
      y += dirSign * step * sin(th)
    of skLeft:
      let dth = dirSign * (step / rMin)
      x += rMin * (sin(th + dth) - sin(th))
      y += rMin * (-cos(th + dth) + cos(th))
      th = wrapPi(th + dth)
    of skRight:
      let dth = -dirSign * (step / rMin)
      x += rMin * (-sin(th + dth) + sin(th))
      y += rMin * (cos(th + dth) - cos(th))
      th = wrapPi(th + dth)

    rem -= step
    if rem <= 1e-5'f32:
      break

  return (x, y, th, lastRev)

var gRsLut*: array[RS_LUT_XY * RS_LUT_XY * RS_LUT_TH, float32]

proc buildRsLut*(rMin: float32) =
  let stepXY = RS_LUT_RANGE / float32(RS_LUT_XY - 1)
  let stepTh = TWO_PI_F / float32(RS_LUT_TH)
  for ix in 0 ..< RS_LUT_XY:
    let dx = (-0.5'f32 * RS_LUT_RANGE + float32(ix) * stepXY) * rMin
    for iy in 0 ..< RS_LUT_XY:
      let dy = (-0.5'f32 * RS_LUT_RANGE + float32(iy) * stepXY) * rMin
      for it in 0 ..< RS_LUT_TH:
        let dth = -PI_F + float32(it) * stepTh
        let p = solveReedsShepp(dx, dy, dth, rMin)
        let idx = (ix * RS_LUT_XY + iy) * RS_LUT_TH + it
        gRsLut[idx] = p.totalLen

proc lookupRsHeuristic*(dx, dy, dth, rMin: float32): float32 {.inline.} =
  let nx = dx / rMin
  let ny = dy / rMin
  let halfR = 0.5'f32 * RS_LUT_RANGE
  if abs(nx) <= halfR and abs(ny) <= halfR:
    let fx = ((nx + halfR) / RS_LUT_RANGE) * float32(RS_LUT_XY - 1)
    let fy = ((ny + halfR) / RS_LUT_RANGE) * float32(RS_LUT_XY - 1)
    let ft = (mod2Pi(dth + PI_F) / TWO_PI_F) * float32(RS_LUT_TH)
    let ix = clamp(int(fx + 0.5'f32), 0, RS_LUT_XY - 1)
    let iy = clamp(int(fy + 0.5'f32), 0, RS_LUT_XY - 1)
    let it = clamp(int(ft), 0, RS_LUT_TH - 1)
    return gRsLut[(ix * RS_LUT_XY + iy) * RS_LUT_TH + it]
  return sqrt(dx * dx + dy * dy)
