import std/math
import loop_blinn

proc glorp_heap_reset() {.importc.}
proc simd_eval_klm4(k4, l4, m4: ptr float32): uint32 {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quant(x: float64): uint64 {.inline.} =
  let s = x * 100000.0
  uint64(int64(if s >= 0.0: s + 0.5 else: s - 0.5))

proc makeCurveCorpus(): seq[CubicBezier] =
  result = @[
    # 1. Serpentine S-curve (two distinct inflection points)
    CubicBezier(p: [
      Vec2(x: 0.0, y: 0.0), Vec2(x: 0.25, y: 1.4),
      Vec2(x: 0.75, y: -0.4), Vec2(x: 1.0, y: 1.0)
    ]),
    # 2. Self-intersecting Loop (double point inside [0, 1])
    CubicBezier(p: [
      Vec2(x: 0.0, y: 0.0), Vec2(x: 1.6, y: 1.2),
      Vec2(x: -0.6, y: 1.2), Vec2(x: 1.0, y: 0.0)
    ]),
    # 3. Finite Cusp (discriminant == 0: 3*d2^2 - 4*d1*d3 == 0)
    # B(t) = (3*t^2 - 3*t + 1, 2*t^3 - 3*t^2 + 1) -> cusp at t=0.5
    CubicBezier(p: [
      Vec2(x: 1.0, y: 1.0), Vec2(x: 0.0, y: 1.0),
      Vec2(x: 0.0, y: 0.0), Vec2(x: 1.0, y: 0.0)
    ]),
    # 4. Cusp at infinity (d1 == 0, d2 != 0: e.g. y = x^3)
    CubicBezier(p: [
      Vec2(x: 0.0, y: 0.0), Vec2(x: 1.0 / 3.0, y: 0.0),
      Vec2(x: 2.0 / 3.0, y: 0.0), Vec2(x: 1.0, y: 1.0)
    ]),
    # 5. Degree-elevated Quadratic (d1 == 0, d2 == 0, d3 != 0)
    CubicBezier(p: [
      Vec2(x: 0.0, y: 0.0), Vec2(x: 1.0 / 3.0, y: 2.0 / 3.0),
      Vec2(x: 2.0 / 3.0, y: 2.0 / 3.0), Vec2(x: 1.0, y: 0.0)
    ]),
    # 6. Collinear Line (d1 == 0, d2 == 0, d3 == 0)
    CubicBezier(p: [
      Vec2(x: 0.0, y: 0.0), Vec2(x: 0.3, y: 0.6),
      Vec2(x: 0.7, y: 1.4), Vec2(x: 1.0, y: 2.0)
    ]),
  ]
  # Add 18 parametric variations covering glyph contours
  for i in 0 ..< 18:
    let f = float64(i)
    let ang = f * 0.34906585
    let amp = 0.6 + 0.25 * sin(ang)
    result.add(CubicBezier(p: [
      Vec2(x: 0.0, y: 0.0),
      Vec2(x: 0.2 + 0.9 * cos(ang), y: amp),
      Vec2(x: 0.8 - 0.9 * sin(ang), y: 1.0 - amp),
      Vec2(x: 1.0, y: 1.0),
    ]))

proc verifyImplicitAndSample(c: CubicBezier, cc: ClassifiedCurve, h: var uint64): bool =
  if cc.kind != ckLine:
    # Verify k^3 - l*m == 0 along 9 curve samples t in [0, 1]
    for s in 0 .. 8:
      let t = float64(s) / 8.0
      let v = evalBernsteinVec3(cc.klm, t)
      let err = abs(v.k * v.k * v.k - v.l * v.m)
      if err > 1e-4 * (1.0 + abs(v.k * v.k * v.k)):
        return false

  # Barycentric sample grid inside control-point hull evaluated via SIMD128
  var k4, l4, m4: array[4, float32]
  for i in 0 .. 3:
    # Four interior barycentric weights summing to 1.0
    let w0 = 0.1 + 0.12 * float64(i)
    let w1 = 0.35 - 0.05 * float64(i)
    let w2 = 0.35 - 0.04 * float64(i)
    let w3 = 1.0 - w0 - w1 - w2
    k4[i] = float32(w0 * cc.klm[0].k + w1 * cc.klm[1].k + w2 * cc.klm[2].k + w3 * cc.klm[3].k)
    l4[i] = float32(w0 * cc.klm[0].l + w1 * cc.klm[1].l + w2 * cc.klm[2].l + w3 * cc.klm[3].l)
    m4[i] = float32(w0 * cc.klm[0].m + w1 * cc.klm[1].m + w2 * cc.klm[2].m + w3 * cc.klm[3].m)

  let mask = simd_eval_klm4(addr k4[0], addr l4[0], addr m4[0])
  h = fnv64(h, uint64(ord(cc.kind)))
  h = fnv64(h, uint64(mask))
  for i in 0 .. 3:
    h = fnv64(h, quant(cc.klm[i].k))
    h = fnv64(h, quant(cc.klm[i].l))
    h = fnv64(h, quant(cc.klm[i].m))
  discard c
  true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  var h = 14695981039346656037'u64
  let curves = makeCurveCorpus()
  var kindCounts: array[CurveKind, int]

  for idx, c in curves:
    let cc = classifyCubic(c)
    inc kindCounts[cc.kind]
    if not verifyImplicitAndSample(c, cc, h):
      return 0xDEAD0000'u64 or uint64(idx)
    if cc.subdivided:
      for sub in cc.subCurves:
        let scc = classifyCubic(sub)
        if not verifyImplicitAndSample(sub, scc, h):
          return 0xDEAD1000'u64 or uint64(idx)

  # Ensure canonical test cases actually hit serpentine, loop, cuspInf, quad, line
  if kindCounts[ckSerpentine] == 0 or kindCounts[ckLoop] == 0 or
     kindCounts[ckCuspInfinity] == 0 or kindCounts[ckQuadratic] == 0 or
     kindCounts[ckLine] == 0:
    return 0xDEAD2000'u64

  for k in CurveKind:
    h = fnv64(h, uint64(kindCounts[k]))

  result = h
