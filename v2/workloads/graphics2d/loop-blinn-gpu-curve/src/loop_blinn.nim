import std/math

type
  Vec2* = object
    x*, y*: float64

  Vec3* = object
    k*, l*, m*: float64

  CurveKind* = enum
    ckSerpentine = 0
    ckLoop = 1
    ckCusp = 2
    ckCuspInfinity = 3
    ckQuadratic = 4
    ckLine = 5

  CubicBezier* = object
    p*: array[4, Vec2]

  ClassifiedCurve* = object
    kind*: CurveKind
    klm*: array[4, Vec3]
    discriminant*: float64
    subdivided*: bool
    subCurves*: seq[CubicBezier]

proc cross2(a, b: Vec2): float64 {.inline.} =
  a.x * b.y - a.y * b.x

proc lerp2(a, b: Vec2, t: float64): Vec2 {.inline.} =
  Vec2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)

proc polyToBernstein(p0, p1, p2, p3: float64): array[4, float64] {.inline.} =
  [
    p0,
    p0 + p1 / 3.0,
    p0 + (2.0 * p1 + p2) / 3.0,
    p0 + p1 + p2 + p3,
  ]

# Multiply (a0 + a1*t)*(b0 + b1*t)*(c0 + c1*t) -> power basis
proc mulLinear3(a0, a1, b0, b1, c0, c1: float64): array[4, float64] {.inline.} =
  let ab0 = a0 * b0
  let ab1 = a0 * b1 + a1 * b0
  let ab2 = a1 * b1
  [
    ab0 * c0,
    ab0 * c1 + ab1 * c0,
    ab1 * c1 + ab2 * c0,
    ab2 * c1,
  ]

proc mulLinear2(a0, a1, b0, b1: float64): array[4, float64] {.inline.} =
  [
    a0 * b0,
    a0 * b1 + a1 * b0,
    a1 * b1,
    0.0,
  ]

proc subdivideBezier*(c: CubicBezier, t: float64): (CubicBezier, CubicBezier) =
  let q0 = lerp2(c.p[0], c.p[1], t)
  let q1 = lerp2(c.p[1], c.p[2], t)
  let q2 = lerp2(c.p[2], c.p[3], t)
  let r0 = lerp2(q0, q1, t)
  let r1 = lerp2(q1, q2, t)
  let s0 = lerp2(r0, r1, t)
  let left = CubicBezier(p: [c.p[0], q0, r0, s0])
  let right = CubicBezier(p: [s0, r1, q2, c.p[3]])
  (left, right)

proc classifyCubic*(c: CubicBezier): ClassifiedCurve =
  const EPS = 1e-7
  let c1 = Vec2(x: 3.0 * (c.p[1].x - c.p[0].x), y: 3.0 * (c.p[1].y - c.p[0].y))
  let c2 = Vec2(x: 3.0 * (c.p[2].x - 2.0 * c.p[1].x + c.p[0].x),
                y: 3.0 * (c.p[2].y - 2.0 * c.p[1].y + c.p[0].y))
  let c3 = Vec2(x: c.p[3].x - 3.0 * c.p[2].x + 3.0 * c.p[1].x - c.p[0].x,
                y: c.p[3].y - 3.0 * c.p[2].y + 3.0 * c.p[1].y - c.p[0].y)

  # Inflection polynomial coefficients in Loop-Blinn convention:
  # 3*d1*t^2 - 3*d2*t + d3 = 0 where B'(t) x B''(t) = 6*(3*d1*t^2 - 3*d2*t + d3)
  let d1 = cross2(c2, c3) / 3.0
  let d2 = -cross2(c1, c3) / 3.0
  let d3 = cross2(c1, c2) / 3.0

  let disc = 3.0 * d2 * d2 - 4.0 * d1 * d3
  result.discriminant = disc
  result.subdivided = false

  var pk, pl, pm: array[4, float64]
  var flipSign = false

  if abs(d1) > EPS:
    if disc > EPS:
      result.kind = ckSerpentine
      let sq = sqrt(disc / 3.0)
      let tl = (d2 + sq) / (2.0 * d1)
      let tm = (d2 - sq) / (2.0 * d1)
      # L(t) = t - tl, M(t) = t - tm
      pk = mulLinear2(-tl, 1.0, -tm, 1.0)
      pl = mulLinear3(-tl, 1.0, -tl, 1.0, -tl, 1.0)
      pm = mulLinear3(-tm, 1.0, -tm, 1.0, -tm, 1.0)
      flipSign = d1 < 0.0
    elif disc < -EPS:
      result.kind = ckLoop
      let sq = sqrt(-disc)
      let td = (d2 + sq) / (2.0 * d1)
      let te = (d2 - sq) / (2.0 * d1)
      pk = mulLinear2(-td, 1.0, -te, 1.0)
      pl = mulLinear3(-td, 1.0, -td, 1.0, -te, 1.0)
      pm = mulLinear3(-td, 1.0, -te, 1.0, -te, 1.0)
      # Check if double point parameter falls inside (0, 1) -> split if so
      var splitT = -1.0
      if td > 0.02 and td < 0.98:
        splitT = td
      elif te > 0.02 and te < 0.98:
        splitT = te
      if splitT > 0.0:
        result.subdivided = true
        let (a, b) = subdivideBezier(c, splitT)
        result.subCurves = @[a, b]
      flipSign = (d1 > 0.0 and pk[0] + pk[1] * 0.5 + pk[2] * 0.25 < 0.0) or (d1 < 0.0)
    else:
      result.kind = ckCusp
      let td = d2 / (2.0 * d1)
      pk = mulLinear2(-td, 1.0, -td, 1.0)
      pl = mulLinear3(-td, 1.0, -td, 1.0, -td, 1.0)
      pm = pl
  elif abs(d2) > EPS:
    result.kind = ckCuspInfinity
    let tm = d3 / (3.0 * d2)
    # L(t) = 1 (root at infinity), M(t) = t - tm
    pk = [-tm, 1.0, 0.0, 0.0]
    pl = [1.0, 0.0, 0.0, 0.0]
    pm = mulLinear3(-tm, 1.0, -tm, 1.0, -tm, 1.0)
    flipSign = d2 < 0.0
  elif abs(d3) > EPS:
    result.kind = ckQuadratic
    # Shift t -> t + 1 so k(t) = t + 1 >= 1 > 0 everywhere on [0, 1]
    pk = [1.0, 1.0, 0.0, 0.0]
    pl = mulLinear2(1.0, 1.0, 1.0, 1.0)
    pm = [1.0, 1.0, 0.0, 0.0]
    flipSign = d3 < 0.0
  else:
    result.kind = ckLine
    pk = [0.0, 0.0, 0.0, 0.0]
    pl = [0.0, 0.0, 0.0, 0.0]
    pm = [0.0, 0.0, 0.0, 0.0]

  let bk = polyToBernstein(pk[0], pk[1], pk[2], pk[3])
  let bl = polyToBernstein(pl[0], pl[1], pl[2], pl[3])
  let bm = polyToBernstein(pm[0], pm[1], pm[2], pm[3])

  let s = if flipSign: -1.0 else: 1.0
  for i in 0 .. 3:
    result.klm[i] = Vec3(k: s * bk[i], l: s * bl[i], m: bm[i])

proc evalBernsteinVec3*(klm: array[4, Vec3], t: float64): Vec3 =
  let u = 1.0 - t
  let u2 = u * u
  let t2 = t * t
  let b0 = u2 * u
  let b1 = 3.0 * u2 * t
  let b2 = 3.0 * u * t2
  let b3 = t2 * t
  Vec3(
    k: b0 * klm[0].k + b1 * klm[1].k + b2 * klm[2].k + b3 * klm[3].k,
    l: b0 * klm[0].l + b1 * klm[1].l + b2 * klm[2].l + b3 * klm[3].l,
    m: b0 * klm[0].m + b1 * klm[1].m + b2 * klm[2].m + b3 * klm[3].m,
  )
