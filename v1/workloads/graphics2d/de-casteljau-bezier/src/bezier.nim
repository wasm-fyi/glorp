type
  Vec2* = object
    x*: float64
    y*: float64

  QuadBezier* = object
    p0*, p1*, p2*: Vec2

  CubicBezier* = object
    p0*, p1*, p2*, p3*: Vec2

  SamplePt* = object
    x*, y*, t*: float64

const
  MaxSamples* = 2048
  MaxStack = 64

type
  QuadTask = object
    c: QuadBezier
    t0, t1: float64
    depth: uint32

  CubicTask = object
    c: CubicBezier
    t0, t1: float64
    depth: uint32

proc fsqrtNr*(x: float64): float64 {.inline.} =
  if x <= 0.0: return 0.0
  var g = if x > 1.0: x * 0.5 else: 1.0
  for _ in 0 ..< 10:
    g = 0.5 * (g + x / g)
  g

proc v2Lerp*(a, b: Vec2, t: float64): Vec2 {.inline.} =
  Vec2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)

proc v2Dist*(a, b: Vec2): float64 {.inline.} =
  let dx = b.x - a.x
  let dy = b.y - a.y
  fsqrtNr(dx * dx + dy * dy)

proc evalQuad*(q: QuadBezier, t: float64): Vec2 {.inline.} =
  let s = 1.0 - t
  Vec2(
    x: s * s * q.p0.x + 2.0 * s * t * q.p1.x + t * t * q.p2.x,
    y: s * s * q.p0.y + 2.0 * s * t * q.p1.y + t * t * q.p2.y
  )

proc evalCubic*(c: CubicBezier, t: float64): Vec2 {.inline.} =
  let s = 1.0 - t
  let s2 = s * s
  let t2 = t * t
  Vec2(
    x: s2 * s * c.p0.x + 3.0 * s2 * t * c.p1.x + 3.0 * s * t2 * c.p2.x + t2 * t * c.p3.x,
    y: s2 * s * c.p0.y + 3.0 * s2 * t * c.p1.y + 3.0 * s * t2 * c.p2.y + t2 * t * c.p3.y
  )

proc splitQuadHalf*(q: QuadBezier, left, right: var QuadBezier) {.inline.} =
  let q01 = v2Lerp(q.p0, q.p1, 0.5)
  let q12 = v2Lerp(q.p1, q.p2, 0.5)
  let mid = v2Lerp(q01, q12, 0.5)
  left = QuadBezier(p0: q.p0, p1: q01, p2: mid)
  right = QuadBezier(p0: mid, p1: q12, p2: q.p2)

proc splitCubicHalf*(c: CubicBezier, left, right: var CubicBezier) {.inline.} =
  let p01 = v2Lerp(c.p0, c.p1, 0.5)
  let p12 = v2Lerp(c.p1, c.p2, 0.5)
  let p23 = v2Lerp(c.p2, c.p3, 0.5)
  let p012 = v2Lerp(p01, p12, 0.5)
  let p123 = v2Lerp(p12, p23, 0.5)
  let mid = v2Lerp(p012, p123, 0.5)
  left = CubicBezier(p0: c.p0, p1: p01, p2: p012, p3: mid)
  right = CubicBezier(p0: mid, p1: p123, p2: p23, p3: c.p3)

proc quadFlatnessSq*(q: QuadBezier): float64 {.inline.} =
  # |P0 - 2*P1 + P2|^2 (midpoint deviation is 0.25 * |P0 - 2*P1 + P2|)
  let dx = q.p0.x - 2.0 * q.p1.x + q.p2.x
  let dy = q.p0.y - 2.0 * q.p1.y + q.p2.y
  dx * dx + dy * dy

proc cubicFlatnessSq*(c: CubicBezier): float64 {.inline.} =
  # Roger/Hain bound: max(|3*P1 - 2*P0 - P3|^2, |3*P2 - P0 - 2*P3|^2) <= (16 * tol)^2
  let ux = 3.0 * c.p1.x - 2.0 * c.p0.x - c.p3.x
  let uy = 3.0 * c.p1.y - 2.0 * c.p0.y - c.p3.y
  let vx = 3.0 * c.p2.x - c.p0.x - 2.0 * c.p3.x
  let vy = 3.0 * c.p2.y - c.p0.y - 2.0 * c.p3.y
  let d1 = ux * ux + uy * uy
  let d2 = vx * vx + vy * vy
  if d1 > d2: d1 else: d2

proc flattenQuad*(q: QuadBezier, tol: float64, outPts: var openArray[SamplePt]): int =
  var stack: array[MaxStack, QuadTask]
  var top = 0
  var count = 0
  let limitSq = 16.0 * tol * tol

  if count < outPts.len:
    outPts[count] = SamplePt(x: q.p0.x, y: q.p0.y, t: 0.0)
    inc count

  stack[top] = QuadTask(c: q, t0: 0.0, t1: 1.0, depth: 0)
  inc top

  while top > 0:
    dec top
    let task = stack[top]
    if quadFlatnessSq(task.c) <= limitSq or task.depth >= 10'u32 or top + 2 >= MaxStack:
      if count < outPts.len:
        outPts[count] = SamplePt(x: task.c.p2.x, y: task.c.p2.y, t: task.t1)
        inc count
    else:
      var l, r: QuadBezier
      splitQuadHalf(task.c, l, r)
      let tm = 0.5 * (task.t0 + task.t1)
      stack[top] = QuadTask(c: r, t0: tm, t1: task.t1, depth: task.depth + 1'u32)
      inc top
      stack[top] = QuadTask(c: l, t0: task.t0, t1: tm, depth: task.depth + 1'u32)
      inc top
  count

proc flattenCubic*(c: CubicBezier, tol: float64, outPts: var openArray[SamplePt]): int =
  var stack: array[MaxStack, CubicTask]
  var top = 0
  var count = 0
  let limitSq = 256.0 * tol * tol

  if count < outPts.len:
    outPts[count] = SamplePt(x: c.p0.x, y: c.p0.y, t: 0.0)
    inc count

  stack[top] = CubicTask(c: c, t0: 0.0, t1: 1.0, depth: 0)
  inc top

  while top > 0:
    dec top
    let task = stack[top]
    if cubicFlatnessSq(task.c) <= limitSq or task.depth >= 10'u32 or top + 2 >= MaxStack:
      if count < outPts.len:
        outPts[count] = SamplePt(x: task.c.p3.x, y: task.c.p3.y, t: task.t1)
        inc count
    else:
      var l, r: CubicBezier
      splitCubicHalf(task.c, l, r)
      let tm = 0.5 * (task.t0 + task.t1)
      stack[top] = CubicTask(c: r, t0: tm, t1: task.t1, depth: task.depth + 1'u32)
      inc top
      stack[top] = CubicTask(c: l, t0: task.t0, t1: tm, depth: task.depth + 1'u32)
      inc top
  count
