{.push checks: off.}
import bspline

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc cSin(x: float64): float64 {.importc: "sin", cdecl.}
proc cCos(x: float64): float64 {.importc: "cos", cdecl.}
proc cExp(x: float64): float64 {.importc: "exp", cdecl.}

proc fnv1a64(h: uint64, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for i in 0..<8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  return x

proc quant64(v: float64, scale: float64): uint64 {.inline.} =
  let s = v * scale
  let q = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  return cast[uint64](q)

proc targetFunc(caseId: int, x: float64): tuple[y, dy: float64] =
  case caseId
  of 0:
    let e = cExp(-0.25 * x)
    let s = cSin(2.5 * x)
    let c = cCos(2.5 * x)
    return (e * s + 0.15 * x * x, e * (2.5 * c - 0.25 * s) + 0.3 * x)
  of 1:
    let denom = 1.0 + 12.0 * x * x
    return (1.0 / denom, -24.0 * x / (denom * denom))
  else:
    let s = cSin(3.2 * x)
    let c = cCos(3.2 * x)
    return (c * (1.0 + 0.4 * x), -3.2 * s * (1.0 + 0.4 * x) + 0.4 * c)

proc verifySpline(sp: CubicBSpline, xs, ys: openArray[float64],
                  a, b: float64, h: var uint64): bool =
  # Check interpolation residual at all data nodes
  for i in 0..<xs.len:
    let (v, _, _) = evalAll(sp, xs[i])
    let err = abs(v - ys[i])
    if err > 1e-10:
      return false

  # Multi-point derivative & SIMD128 value evaluation across 192 interior points
  let mEval = 192
  var i = 0
  while i + 1 < mEval:
    let x0 = a + (b - a) * (float64(i) + 0.37) / float64(mEval)
    let x1 = a + (b - a) * (float64(i + 1) + 0.37) / float64(mEval)

    let sp0 = findSpan(sp.knots, sp.nCtrl, 3, x0)
    let sp1 = findSpan(sp.knots, sp.nCtrl, 3, x1)
    var w0, c0, w1, c1: array[4, float64]
    basisFuns(sp.knots, sp0, 3, x0, w0)
    basisFuns(sp.knots, sp1, 3, x1, w1)
    for k in 0..3:
      c0[k] = sp.ctrl[int(sp0) - 3 + k]
      c1[k] = sp.ctrl[int(sp1) - 3 + k]

    var r0, r1: float64
    let sq = simdDotPair(addr w0[0], addr c0[0], addr w1[0], addr c1[0], addr r0, addr r1)
    let (_, d10, d20) = evalAll(sp, x0)
    let (_, d11, d21) = evalAll(sp, x1)

    h = fnv1a64(h, quant64(r0, 1e9))
    h = fnv1a64(h, quant64(d10, 1e8))
    h = fnv1a64(h, quant64(d20, 1e7))
    h = fnv1a64(h, quant64(r1, 1e9))
    h = fnv1a64(h, quant64(d11, 1e8))
    h = fnv1a64(h, quant64(d21, 1e7))
    h = fnv1a64(h, quant64(sq, 1e8))
    i += 2

  return true

proc benchmark(): uint64 {.exportc.} =
  glorpHeapReset()
  var h = 14695981039346656037'u64

  for caseId in 0..2:
    let a = -1.2
    let b = 1.6
    let n = 36 + caseId * 12

    # 1) Uniform nodes: both clamped and not-a-knot
    var xsU = newSeq[float64](n + 1)
    var ysU = newSeq[float64](n + 1)
    for j in 0..n:
      let x = a + (b - a) * float64(j) / float64(n)
      xsU[j] = x
      ysU[j] = targetFunc(caseId, x).y

    let (_, dy0) = targetFunc(caseId, a)
    let (_, dyn) = targetFunc(caseId, b)
    let spClampedU = buildClampedBSpline(xsU, ysU, dy0, dyn)
    if not verifySpline(spClampedU, xsU, ysU, a, b, h):
      return 0xDEAD0000'u64 or uint64(caseId * 4 + 0)

    let spNakU = buildNotAKnotBSpline(xsU, ysU)
    if not verifySpline(spNakU, xsU, ysU, a, b, h):
      return 0xDEAD0000'u64 or uint64(caseId * 4 + 1)

    # 2) Scattered / non-uniform Chebyshev-clustered nodes
    var xsS = newSeq[float64](n + 1)
    var ysS = newSeq[float64](n + 1)
    for j in 0..n:
      let t = float64(j) / float64(n)
      # Non-uniform monotone warp: denser near boundaries & center
      let w = 0.5 * (1.0 - cCos(3.14159265358979323846 * t))
      let x = a + (b - a) * (0.75 * w + 0.25 * t)
      xsS[j] = x
      ysS[j] = targetFunc(caseId, x).y

    let spClampedS = buildClampedBSpline(xsS, ysS, dy0, dyn)
    if not verifySpline(spClampedS, xsS, ysS, a, b, h):
      return 0xDEAD0000'u64 or uint64(caseId * 4 + 2)

    let spNakS = buildNotAKnotBSpline(xsS, ysS)
    if not verifySpline(spNakS, xsS, ysS, a, b, h):
      return 0xDEAD0000'u64 or uint64(caseId * 4 + 3)

  return h
