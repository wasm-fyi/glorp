{.push checks: off.}

type
  CubicBSpline* = object
    degree*: int32
    nCtrl*: int32
    knots*: seq[float64]
    ctrl*: seq[float64]
    d1Ctrl*: seq[float64]
    d2Ctrl*: seq[float64]

proc simdDotPair*(w0, c0, w1, c1: ptr float64, out0, out1: ptr float64): float64 {.
  importc: "simd_bspline_dot_pair", cdecl.}

proc findSpan*(knots: openArray[float64], nCtrl: int32, deg: int32, x: float64): int32 =
  if x >= knots[nCtrl]:
    return nCtrl - 1
  if x <= knots[deg]:
    return deg
  var lo = deg
  var hi = nCtrl
  var mid = (lo + hi) shr 1
  while x < knots[mid] or x >= knots[mid + 1]:
    if x < knots[mid]:
      hi = mid
    else:
      lo = mid
    mid = (lo + hi) shr 1
  return mid

proc basisFuns*(knots: openArray[float64], span: int32, deg: int32, x: float64,
                nOut: var array[4, float64]) =
  var left: array[4, float64]
  var right: array[4, float64]
  nOut[0] = 1.0
  for j in 1..int(deg):
    left[j] = x - knots[span + 1 - int32(j)]
    right[j] = knots[span + int32(j)] - x
    var saved = 0.0
    for r in 0..<j:
      let temp = nOut[r] / (right[r + 1] + left[j - r])
      nOut[r] = saved + right[r + 1] * temp
      saved = left[j - r] * temp
    nOut[j] = saved

proc buildDerivativeControls(sp: var CubicBSpline) =
  let n = int(sp.nCtrl)
  sp.d1Ctrl = newSeq[float64](n - 1)
  for i in 0..<(n - 1):
    let dt = sp.knots[i + 4] - sp.knots[i + 1]
    if dt > 1e-15:
      sp.d1Ctrl[i] = 3.0 * (sp.ctrl[i + 1] - sp.ctrl[i]) / dt
    else:
      sp.d1Ctrl[i] = 0.0

  sp.d2Ctrl = newSeq[float64](n - 2)
  for i in 0..<(n - 2):
    let dt = sp.knots[i + 4] - sp.knots[i + 2]
    if dt > 1e-15:
      sp.d2Ctrl[i] = 2.0 * (sp.d1Ctrl[i + 1] - sp.d1Ctrl[i]) / dt
    else:
      sp.d2Ctrl[i] = 0.0

proc solveTridiagonal(a, b, c, d: var seq[float64], x: var seq[float64], m: int) =
  if m <= 0: return
  for i in 1..<m:
    let w = a[i] / b[i - 1]
    b[i] = b[i] - w * c[i - 1]
    d[i] = d[i] - w * d[i - 1]
  x[m - 1] = d[m - 1] / b[m - 1]
  var i = m - 2
  while i >= 0:
    x[i] = (d[i] - c[i] * x[i + 1]) / b[i]
    dec i

proc buildClampedBSpline*(xs, ys: openArray[float64], d0, dn: float64): CubicBSpline =
  let nPts = xs.len # n + 1 points (indices 0..n)
  let n = nPts - 1
  let mCtrl = n + 3 # control points P_0 .. P_{n+2}

  result.degree = 3
  result.nCtrl = int32(mCtrl)
  result.knots = newSeq[float64](mCtrl + 4)
  for k in 0..3:
    result.knots[k] = xs[0]
    result.knots[mCtrl + k] = xs[n]
  for i in 1..<n:
    result.knots[i + 3] = xs[i]

  result.ctrl = newSeq[float64](mCtrl)
  result.ctrl[0] = ys[0]
  result.ctrl[1] = ys[0] + ((xs[1] - xs[0]) / 3.0) * d0
  result.ctrl[mCtrl - 2] = ys[n] - ((xs[n] - xs[n - 1]) / 3.0) * dn
  result.ctrl[mCtrl - 1] = ys[n]

  # Interior unknowns P_2 .. P_n (total n - 1 equations for i = 1 .. n - 1)
  let m = n - 1
  var a = newSeq[float64](m)
  var b = newSeq[float64](m)
  var c = newSeq[float64](m)
  var rhs = newSeq[float64](m)
  var sol = newSeq[float64](m)

  for eq in 0..<m:
    let xi = xs[eq + 1]
    let span = findSpan(result.knots, int32(mCtrl), 3, xi)
    var nb: array[4, float64]
    basisFuns(result.knots, span, 3, xi, nb)
    var r = ys[eq + 1]
    for k in 0..3:
      let col = int(span) - 3 + k
      let w = nb[k]
      if col == 1:
        r -= w * result.ctrl[1]
      elif col == mCtrl - 2:
        r -= w * result.ctrl[mCtrl - 2]
      elif col >= 2 and col <= n:
        let uIdx = col - 2
        if uIdx == eq - 1: a[eq] = w
        elif uIdx == eq: b[eq] = w
        elif uIdx == eq + 1: c[eq] = w
    rhs[eq] = r

  solveTridiagonal(a, b, c, rhs, sol, m)
  for eq in 0..<m:
    result.ctrl[eq + 2] = sol[eq]

  buildDerivativeControls(result)

proc buildNotAKnotBSpline*(xs, ys: openArray[float64]): CubicBSpline =
  let nPts = xs.len # n + 1 points, n >= 4
  let n = nPts - 1
  let mCtrl = n + 1 # P_0 .. P_n

  result.degree = 3
  result.nCtrl = int32(mCtrl)
  result.knots = newSeq[float64](mCtrl + 4)
  for k in 0..3:
    result.knots[k] = xs[0]
    result.knots[mCtrl + k] = xs[n]
  # Omit xs[1] and xs[n-1] so spline is C^infty at those nodes (not-a-knot)
  for i in 2..(n - 2):
    result.knots[i + 2] = xs[i]

  result.ctrl = newSeq[float64](mCtrl)
  result.ctrl[0] = ys[0]
  result.ctrl[n] = ys[n]

  # Interior unknowns P_1 .. P_{n-1} (m = n - 1 equations, i = 1 .. n - 1)
  # Row 0 (at x_1) has columns P_1, P_2, P_3 (one super-superdiagonal entry e0 at col=3).
  # Row m-1 (at x_{n-1}) has columns P_{n-3}, P_{n-2}, P_{n-1} (one sub-subdiagonal entry fLast at col=n-3).
  let m = n - 1
  var a = newSeq[float64](m)
  var b = newSeq[float64](m)
  var c = newSeq[float64](m)
  var rhs = newSeq[float64](m)
  var sol = newSeq[float64](m)
  var e0 = 0.0
  var fLast = 0.0

  for eq in 0..<m:
    let xi = xs[eq + 1]
    let span = findSpan(result.knots, int32(mCtrl), 3, xi)
    var nb: array[4, float64]
    basisFuns(result.knots, span, 3, xi, nb)
    var r = ys[eq + 1]
    for k in 0..3:
      let col = int(span) - 3 + k
      let w = nb[k]
      if col == 0:
        r -= w * result.ctrl[0]
      elif col == n:
        r -= w * result.ctrl[n]
      elif col >= 1 and col <= n - 1:
        let uIdx = col - 1
        if uIdx == eq - 1: a[eq] = w
        elif uIdx == eq: b[eq] = w
        elif uIdx == eq + 1: c[eq] = w
        elif eq == 0 and uIdx == 2: e0 = w
        elif eq == m - 1 and uIdx == m - 3: fLast = w
    rhs[eq] = r

  # Eliminate e0 at (0, 2) using row 1 (which has a[1], b[1], c[1] at cols 0, 1, 2)
  if e0 != 0.0:
    let alpha = e0 / c[1]
    b[0] -= alpha * a[1]
    c[0] -= alpha * b[1]
    rhs[0] -= alpha * rhs[1]

  # Eliminate fLast at (m-1, m-3) using row m-2 (which has a[m-2], b[m-2], c[m-2] at cols m-3, m-2, m-1)
  if fLast != 0.0:
    let beta = fLast / a[m - 2]
    a[m - 1] -= beta * b[m - 2]
    b[m - 1] -= beta * c[m - 2]
    rhs[m - 1] -= beta * rhs[m - 2]

  solveTridiagonal(a, b, c, rhs, sol, m)
  for eq in 0..<m:
    result.ctrl[eq + 1] = sol[eq]

  buildDerivativeControls(result)

proc evalAll*(sp: CubicBSpline, x: float64): tuple[val, d1, d2: float64] =
  let span = findSpan(sp.knots, sp.nCtrl, 3, x)
  var n3: array[4, float64]
  basisFuns(sp.knots, span, 3, x, n3)
  var v = 0.0
  for k in 0..3:
    v += n3[k] * sp.ctrl[int(span) - 3 + k]

  # First derivative using quadratic B-spline on knots[1 .. nCtrl+2]
  var left2: array[3, float64]
  var right2: array[3, float64]
  var n2: array[3, float64]
  n2[0] = 1.0
  for j in 1..2:
    left2[j] = x - sp.knots[span + 1 - int32(j)]
    right2[j] = sp.knots[span + int32(j)] - x
    var saved = 0.0
    for r in 0..<j:
      let temp = n2[r] / (right2[r + 1] + left2[j - r])
      n2[r] = saved + right2[r + 1] * temp
      saved = left2[j - r] * temp
    n2[j] = saved
  var dv = 0.0
  for k in 0..2:
    let idx = int(span) - 3 + k
    if idx >= 0 and idx < sp.d1Ctrl.len:
      dv += n2[k] * sp.d1Ctrl[idx]

  # Second derivative using linear B-spline on knots[2 .. nCtrl+1]
  let dt1 = sp.knots[span + 1] - sp.knots[span]
  var ddv = 0.0
  if dt1 > 1e-15:
    let u = (x - sp.knots[span]) / dt1
    let idx0 = int(span) - 3
    let idx1 = int(span) - 2
    let c0 = if idx0 >= 0 and idx0 < sp.d2Ctrl.len: sp.d2Ctrl[idx0] else: 0.0
    let c1 = if idx1 >= 0 and idx1 < sp.d2Ctrl.len: sp.d2Ctrl[idx1] else: 0.0
    ddv = (1.0 - u) * c0 + u * c1

  return (v, dv, ddv)
