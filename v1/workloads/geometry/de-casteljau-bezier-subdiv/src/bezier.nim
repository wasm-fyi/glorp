{.push checks: off.}

proc sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}

const
  MaxFlattenPoints* = 2048
  MaxSubdivDepth* = 14

type
  Vec2* = object
    x*: float64
    y*: float64

  CubicBezier* = object
    p*: array[4, Vec2]

  FlattenBuffer* = object
    pts*: array[MaxFlattenPoints, Vec2]
    arcLen*: array[MaxFlattenPoints, float64]
    count*: int32

proc lerpVec2*(a, b: Vec2, t: float64): Vec2 {.inline.} =
  Vec2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)

proc dist*(a, b: Vec2): float64 {.inline.} =
  let dx = b.x - a.x
  let dy = b.y - a.y
  sqrt(dx * dx + dy * dy)

# Evaluates a cubic Bezier at parameter t in [0, 1] using de Casteljau's algorithm.
proc evalDeCasteljau*(c: CubicBezier, t: float64): Vec2 =
  let q0 = lerpVec2(c.p[0], c.p[1], t)
  let q1 = lerpVec2(c.p[1], c.p[2], t)
  let q2 = lerpVec2(c.p[2], c.p[3], t)
  let r0 = lerpVec2(q0, q1, t)
  let r1 = lerpVec2(q1, q2, t)
  lerpVec2(r0, r1, t)

# Subdivides a cubic Bezier at t into left and right sub-curves via de Casteljau's pyramid.
proc splitDeCasteljau*(c: CubicBezier, t: float64, left, right: var CubicBezier) =
  let p01 = lerpVec2(c.p[0], c.p[1], t)
  let p12 = lerpVec2(c.p[1], c.p[2], t)
  let p23 = lerpVec2(c.p[2], c.p[3], t)
  let p012 = lerpVec2(p01, p12, t)
  let p123 = lerpVec2(p12, p23, t)
  let p0123 = lerpVec2(p012, p123, t)

  left.p[0] = c.p[0]
  left.p[1] = p01
  left.p[2] = p012
  left.p[3] = p0123

  right.p[0] = p0123
  right.p[1] = p123
  right.p[2] = p23
  right.p[3] = c.p[3]

# Hain / Wang flatness error bound: max(|3*P1 - 2*P0 - P3|, |3*P2 - P0 - 2*P3|) / 4
# combined with perpendicular deviation from chord P0->P3.
proc curveFlatnessSq*(c: CubicBezier): float64 =
  let ux = 3.0 * c.p[1].x - 2.0 * c.p[0].x - c.p[3].x
  let uy = 3.0 * c.p[1].y - 2.0 * c.p[0].y - c.p[3].y
  let vx = 3.0 * c.p[2].x - c.p[0].x - 2.0 * c.p[3].x
  let vy = 3.0 * c.p[2].y - c.p[0].y - 2.0 * c.p[3].y
  let u2 = ux * ux + uy * uy
  let v2 = vx * vx + vy * vy
  let m = if u2 > v2: u2 else: v2
  m * (1.0 / 16.0)

proc appendPoint(buf: var FlattenBuffer, pt: Vec2) {.inline.} =
  if buf.count < MaxFlattenPoints:
    let idx = buf.count
    buf.pts[idx] = pt
    if idx == 0:
      buf.arcLen[0] = 0.0
    else:
      buf.arcLen[idx] = buf.arcLen[idx - 1] + dist(buf.pts[idx - 1], pt)
    buf.count = idx + 1

proc subdivideRec(c: CubicBezier, tolSq: float64, depth: int32, buf: var FlattenBuffer) =
  if depth >= MaxSubdivDepth or curveFlatnessSq(c) <= tolSq:
    appendPoint(buf, c.p[3])
    return
  var left, right: CubicBezier
  splitDeCasteljau(c, 0.5, left, right)
  subdivideRec(left, tolSq, depth + 1, buf)
  subdivideRec(right, tolSq, depth + 1, buf)

proc flattenCubic*(c: CubicBezier, tol: float64, buf: var FlattenBuffer) =
  buf.count = 0
  appendPoint(buf, c.p[0])
  subdivideRec(c, tol * tol, 0, buf)

proc totalLength*(buf: FlattenBuffer): float64 {.inline.} =
  if buf.count <= 0: return 0.0
  buf.arcLen[buf.count - 1]

# Binary search on the arc-length lookup table to resample at distance s.
proc sampleByArcLength*(buf: FlattenBuffer, s: float64): Vec2 =
  if buf.count <= 1:
    return buf.pts[0]
  let total = buf.arcLen[buf.count - 1]
  if s <= 0.0: return buf.pts[0]
  if s >= total: return buf.pts[buf.count - 1]

  var lo: int32 = 0
  var hi: int32 = buf.count - 1
  while lo + 1 < hi:
    let mid = (lo + hi) shr 1
    if buf.arcLen[mid] <= s:
      lo = mid
    else:
      hi = mid

  let segLen = buf.arcLen[hi] - buf.arcLen[lo]
  if segLen <= 1e-15:
    return buf.pts[lo]
  let alpha = (s - buf.arcLen[lo]) / segLen
  lerpVec2(buf.pts[lo], buf.pts[hi], alpha)
