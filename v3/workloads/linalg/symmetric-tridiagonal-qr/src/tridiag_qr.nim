import std/math

proc applyGivensRows*(r0: ptr float64, r1: ptr float64, length: cint, c: float64, s: float64) {.
  importc: "stqr_apply_givens_rows", cdecl.}

proc dotTail*(a: ptr float64, b: ptr float64, length: cint): float64 {.
  importc: "stqr_dot_tail", cdecl.}

type
  TridiagEigen* = object
    n*: int
    evals*: seq[float64]  # sorted ascending
    zt*: seq[float64]     # Z^T (n x n), row k is eigenvector k
    sweeps*: int
    deflations*: int

proc hypot2(a, b: float64): float64 {.inline.} =
  let aa = abs(a)
  let bb = abs(b)
  if aa > bb:
    let r = bb / aa
    aa * sqrt(1.0 + r * r)
  elif bb != 0.0:
    let r = aa / bb
    bb * sqrt(1.0 + r * r)
  else:
    0.0

proc wilkinsonShift(a0, a1, b0: float64): float64 {.inline.} =
  let d = 0.5 * (a0 - a1)
  let r = hypot2(d, b0)
  if r == 0.0:
    return a1
  let sgn = if d >= 0.0: 1.0 else: -1.0
  a1 - (b0 * b0) / (d + sgn * r)

proc solveSymmetricTridiagQR*(alphaIn: seq[float64], betaIn: seq[float64]): TridiagEigen =
  let n = alphaIn.len
  var a = alphaIn
  var b = newSeq[float64](n)
  for i in 0 ..< (n - 1):
    b[i] = betaIn[i]

  var zt = newSeq[float64](n * n)
  for i in 0 ..< n:
    zt[i * n + i] = 1.0

  var tnorm = 0.0
  for i in 0 ..< n:
    if abs(a[i]) > tnorm: tnorm = abs(a[i])
  for i in 0 ..< (n - 1):
    if abs(b[i]) > tnorm: tnorm = abs(b[i])

  let eps = 2.220446049250313e-16
  let tol = 64.0 * eps
  let thresh = tol * max(1.0, tnorm)

  var sweeps = 0
  var deflations = 0
  let maxSweeps = 50 * n

  var q = n - 1
  while q > 0:
    var p = q
    while p > 0:
      if abs(b[p - 1]) <= tol * (abs(a[p - 1]) + abs(a[p])) or abs(b[p - 1]) <= thresh:
        b[p - 1] = 0.0
        inc deflations
        break
      dec p

    if p == q:
      dec q
      continue

    inc sweeps
    if sweeps > maxSweeps:
      break

    let mu = wilkinsonShift(a[q - 1], a[q], b[q - 1])
    var x = a[p] - mu
    var z = b[p]

    for k in p ..< q:
      let r = hypot2(x, z)
      let c = if r > 0.0: x / r else: 1.0
      let s = if r > 0.0: z / r else: 0.0
      if k > p:
        b[k - 1] = r

      let ak = a[k]
      let bk = b[k]
      let ak1 = a[k + 1]

      let c2 = c * c
      let s2 = s * s
      let cs = c * s

      a[k] = c2 * ak + 2.0 * cs * bk + s2 * ak1
      a[k + 1] = s2 * ak - 2.0 * cs * bk + c2 * ak1
      b[k] = cs * (ak1 - ak) + (c2 - s2) * bk

      applyGivensRows(addr zt[k * n], addr zt[(k + 1) * n], cint(n), c, s)

      if k + 1 < q:
        let bk1 = b[k + 1]
        x = b[k]
        z = s * bk1
        b[k + 1] = c * bk1

  # Sort eigenvalues ascending with corresponding eigenvectors
  for i in 0 ..< (n - 1):
    var best = i
    for j in (i + 1) ..< n:
      if a[j] < a[best]:
        best = j
    if best != i:
      swap(a[i], a[best])
      for col in 0 ..< n:
        swap(zt[i * n + col], zt[best * n + col])

  # Canonicalize sign of each eigenvector (largest-magnitude entry positive)
  for i in 0 ..< n:
    var maxIdx = 0
    var maxVal = -1.0
    let base = i * n
    for col in 0 ..< n:
      let av = abs(zt[base + col])
      if av > maxVal:
        maxVal = av
        maxIdx = col
    if zt[base + maxIdx] < 0.0:
      for col in 0 ..< n:
        zt[base + col] = -zt[base + col]

  TridiagEigen(
    n: n,
    evals: a,
    zt: zt,
    sweeps: sweeps,
    deflations: deflations
  )

proc verifyTridiagResiduals*(alpha: seq[float64], beta: seq[float64], res: TridiagEigen): (float64, float64) =
  let n = res.n
  var tNorm2 = 0.0
  for i in 0 ..< n:
    tNorm2 += alpha[i] * alpha[i]
  for i in 0 ..< (n - 1):
    tNorm2 += 2.0 * beta[i] * beta[i]

  var res2 = 0.0
  for k in 0 ..< n:
    let lam = res.evals[k]
    let base = k * n
    for i in 0 ..< n:
      var tz = alpha[i] * res.zt[base + i]
      if i > 0:
        tz += beta[i - 1] * res.zt[base + i - 1]
      if i + 1 < n:
        tz += beta[i] * res.zt[base + i + 1]
      let diff = tz - lam * res.zt[base + i]
      res2 += diff * diff

  var ortho2 = 0.0
  for i in 0 ..< n:
    for j in i ..< n:
      let dot = dotTail(addr res.zt[i * n], addr res.zt[j * n], cint(n))
      let target = if i == j: 1.0 else: 0.0
      let err = dot - target
      ortho2 += (if i == j: err * err else: 2.0 * err * err)

  (sqrt(res2) / max(1.0, sqrt(tNorm2)), sqrt(ortho2))
