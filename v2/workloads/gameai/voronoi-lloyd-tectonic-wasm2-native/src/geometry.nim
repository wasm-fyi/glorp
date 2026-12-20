{.push checks: off.}

type
  Vec2* = object
    x*: float64
    y*: float64

const
  MaxPolyVerts* = 32

type
  Polygon* = object
    verts*: array[MaxPolyVerts, Vec2]
    len*: int32

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc rand01*(state: var uint64): float64 {.inline.} =
  let r = splitmix64(state) shr 11
  float64(r) * (1.0 / 9007199254740992.0)

proc abs64*(x: float64): float64 {.inline.} =
  if x < 0.0: -x else: x

proc min64*(a, b: float64): float64 {.inline.} =
  if a < b: a else: b

proc max64*(a, b: float64): float64 {.inline.} =
  if a > b: a else: b

proc clamp64*(x, lo, hi: float64): float64 {.inline.} =
  if x < lo: lo
  elif x > hi: hi
  else: x

proc sqrt64*(x: float64): float64 {.inline.} =
  if x <= 0.0:
    return 0.0
  # IEEE-754 fast initial approximation + 5 Newton iterations
  var bits = cast[uint64](x)
  bits = (bits shr 1) + 0x1ff8000000000000'u64
  var y = cast[float64](bits)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y = 0.5 * (y + x / y)
  y

proc distSq*(a, b: Vec2): float64 {.inline.} =
  let dx = a.x - b.x
  let dy = a.y - b.y
  dx * dx + dy * dy

proc dist*(a, b: Vec2): float64 {.inline.} =
  sqrt64(distSq(a, b))

proc dot*(a, b: Vec2): float64 {.inline.} =
  a.x * b.x + a.y * b.y

proc clipPolygonHalfPlane*(poly: var Polygon; nx, ny, c: float64) =
  ## Clips convex polygon `poly` against half-plane nx*x + ny*y <= c.
  let n = poly.len
  if n < 3:
    poly.len = 0
    return

  var outVerts: array[MaxPolyVerts, Vec2]
  var outLen: int32 = 0

  var prev = poly.verts[n - 1]
  var prevVal = nx * prev.x + ny * prev.y - c
  var prevInside = prevVal <= 1e-9

  for i in 0'i32 ..< n:
    let cur = poly.verts[i]
    let curVal = nx * cur.x + ny * cur.y - c
    let curInside = curVal <= 1e-9

    if curInside != prevInside:
      let denom = prevVal - curVal
      var t = 0.5
      if abs64(denom) > 1e-12:
        t = clamp64(prevVal / denom, 0.0, 1.0)
      if outLen < MaxPolyVerts:
        outVerts[outLen] = Vec2(
          x: prev.x + t * (cur.x - prev.x),
          y: prev.y + t * (cur.y - prev.y)
        )
        outLen += 1

    if curInside:
      if outLen < MaxPolyVerts:
        outVerts[outLen] = cur
        outLen += 1

    prev = cur
    prevVal = curVal
    prevInside = curInside

  poly.len = outLen
  for i in 0'i32 ..< outLen:
    poly.verts[i] = outVerts[i]

proc polygonAreaAndCentroid*(poly: Polygon; area: var float64; centroid: var Vec2) =
  let n = poly.len
  if n < 3:
    area = 0.0
    centroid = Vec2(x: 0.0, y: 0.0)
    return

  var twiceArea = 0.0
  var cx = 0.0
  var cy = 0.0
  for i in 0'i32 ..< n:
    let j = if i + 1 < n: i + 1 else: 0'i32
    let p0 = poly.verts[i]
    let p1 = poly.verts[j]
    let cross = p0.x * p1.y - p1.x * p0.y
    twiceArea += cross
    cx += (p0.x + p1.x) * cross
    cy += (p0.y + p1.y) * cross

  area = abs64(twiceArea) * 0.5
  if abs64(twiceArea) > 1e-9:
    let inv = 1.0 / (3.0 * twiceArea)
    centroid = Vec2(x: cx * inv, y: cy * inv)
  else:
    var sx = 0.0
    var sy = 0.0
    for i in 0'i32 ..< n:
      sx += poly.verts[i].x
      sy += poly.verts[i].y
    let invN = 1.0 / float64(n)
    centroid = Vec2(x: sx * invN, y: sy * invN)
