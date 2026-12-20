{.push checks: off.}

import bezier

var gBuf: FlattenBuffer

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc quant(v: float64): uint64 {.inline.} =
  let s = v * 1000000.0
  let q = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  uint64(q)

proc absF64(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc verifyBezierKAT(): bool =
  # 1. Collinear cubic Bezier flattens without extra subdivisions (count == 2)
  let line = CubicBezier(p: [
    Vec2(x: 0.0, y: 0.0),
    Vec2(x: 1.0, y: 2.0),
    Vec2(x: 2.0, y: 4.0),
    Vec2(x: 3.0, y: 6.0)
  ])
  flattenCubic(line, 0.001, gBuf)
  if gBuf.count != 2 or absF64(totalLength(gBuf) - sqrt(45.0)) > 1e-9:
    return false

  # 2. Symmetric arch cubic Bezier: check evalDeCasteljau(0.5) and splitDeCasteljau(0.5)
  let arch = CubicBezier(p: [
    Vec2(x: 0.0, y: 0.0),
    Vec2(x: 0.0, y: 4.0),
    Vec2(x: 4.0, y: 4.0),
    Vec2(x: 4.0, y: 0.0)
  ])
  let mid = evalDeCasteljau(arch, 0.5)
  # Analytical midpoint: x=2.0, y = 3*0.25*0.5*4 + 3*0.5*0.25*4 = 3.0
  if absF64(mid.x - 2.0) > 1e-12 or absF64(mid.y - 3.0) > 1e-12:
    return false

  var left, right: CubicBezier
  splitDeCasteljau(arch, 0.5, left, right)
  if absF64(left.p[3].x - mid.x) > 1e-12 or absF64(right.p[0].y - mid.y) > 1e-12:
    return false

  flattenCubic(arch, 0.001, gBuf)
  if gBuf.count < 8:
    return false
  let halfPt = sampleByArcLength(gBuf, 0.5 * totalLength(gBuf))
  if absF64(halfPt.x - 2.0) > 1e-3 or absF64(halfPt.y - 3.0) > 1e-3:
    return false
  true

proc benchmark*(): uint64 {.exportc.} =
  if not verifyBezierKAT():
    return 0xDEAD0001'u64

  var acc = 14695981039346656037'u64
  let tols = [0.05, 0.005, 0.0005]

  # 32-curve glyph/spline corpus flattened across 3 tolerances + uniform arc-length resampling
  for i in 0 ..< 32:
    let fi = float64(i)
    let ang = fi * 0.37
    let r = 8.0 + 3.0 * sin(fi * 0.5)
    let p0 = Vec2(x: r * cos(ang), y: r * sin(ang))
    let p3 = Vec2(x: r * cos(ang + 0.9), y: r * sin(ang + 0.9))
    let p1 = Vec2(x: p0.x - 4.5 * sin(ang + 0.3), y: p0.y + 4.5 * cos(ang + 0.3))
    let p2 = Vec2(x: p3.x + 4.5 * sin(ang + 1.2), y: p3.y - 4.5 * cos(ang + 1.2))
    let curve = CubicBezier(p: [p0, p1, p2, p3])

    for ti in 0 ..< 3:
      flattenCubic(curve, tols[ti], gBuf)
      let len = totalLength(gBuf)
      acc = fnv1a64(acc, uint64(gBuf.count))
      acc = fnv1a64(acc, quant(len))

      # Resample 12 uniform arc-length stations using binary search on arcLen table
      for k in 1 ..< 12:
        let s = len * (float64(k) / 12.0)
        let pt = sampleByArcLength(gBuf, s)
        acc = fnv1a64(acc, quant(pt.x))
        acc = fnv1a64(acc, quant(pt.y))

  acc
