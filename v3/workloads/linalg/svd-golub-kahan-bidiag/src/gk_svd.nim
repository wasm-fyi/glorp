import std/math
import bidiag

type
  SvdResult* = object
    m*: int
    n*: int
    r*: int
    s*: seq[float64]    # singular values sorted descending, length r
    ut*: seq[float64]   # U^T (r x m)
    vt*: seq[float64]   # V^T (r x n)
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

proc givens(a, b: float64): (float64, float64, float64) {.inline.} =
  ## Returns (c, s, r) such that:
  ##   [ c  s] [a] = [r]
  ##   [-s  c] [b]   [0]
  if b == 0.0:
    return (1.0, 0.0, a)
  if a == 0.0:
    let sgn = if b >= 0.0: 1.0 else: -1.0
    return (0.0, sgn, abs(b))
  let r = hypot2(a, b)
  (a / r, b / r, r)

proc wilkinsonShift(d0, d1, e0, e1: float64): float64 {.inline.} =
  ## Eigenvalue of trailing 2x2 submatrix of B^T B closer to bottom-right entry.
  ## Trailing 2x2 of B^T B is:
  ##   [ a11  a12 ] = [ d0^2 + e0^2   d0*e1      ]
  ##   [ a12  a22 ]   [ d0*e1         d1^2 + e1^2 ]
  let a11 = d0 * d0 + e0 * e0
  let a22 = d1 * d1 + e1 * e1
  let a12 = d0 * e1
  let delta = 0.5 * (a11 - a22)
  let denom = abs(delta) + hypot2(delta, a12)
  if denom == 0.0:
    return a22
  let signDelta = if delta >= 0.0: 1.0 else: -1.0
  a22 - (a12 * a12) / (delta + signDelta * hypot2(delta, a12))

proc zeroRowChase(d: var seq[float64], e: var seq[float64], ut: var seq[float64],
                  m, k, q: int) =
  ## Given d[k] == 0 with k < q, chases e[k] out across columns k+1 .. q
  ## using left Givens rotations (updating rows of ut).
  var f = e[k]
  e[k] = 0.0
  for j in (k + 1) .. q:
    let (c, s, rNew) = givens(d[j], f)
    d[j] = rNew
    if j < q:
      f = -s * e[j]
      e[j] = c * e[j]
    # Left Givens applied to rows (j, k) of B -> same rotation on rows (j, k) of U^T
    applyGivensRows(addr ut[j * m], addr ut[k * m], cint(m), c, s)

proc zeroColChase(d: var seq[float64], e: var seq[float64], vt: var seq[float64],
                  n, p, q: int) =
  ## Given d[q] == 0 with p < q, chases e[q-1] out up column q-1 .. p
  ## using right Givens rotations (updating rows of vt).
  var f = e[q - 1]
  e[q - 1] = 0.0
  for j in countdown(q - 1, p):
    let (c, s, rNew) = givens(d[j], f)
    d[j] = rNew
    if j > p:
      f = -s * e[j - 1]
      e[j - 1] = c * e[j - 1]
    applyGivensRows(addr vt[j * n], addr vt[q * n], cint(n), c, s)

proc golubKahanStep(d: var seq[float64], e: var seq[float64],
                    ut: var seq[float64], vt: var seq[float64],
                    m, n, p, q: int, zeroShift: bool) =
  var y: float64
  var z: float64
  if zeroShift:
    y = d[p]
    z = e[p]
  else:
    let ePrev = if q - 1 > p: e[q - 2] else: 0.0
    let mu = wilkinsonShift(d[q - 1], d[q], ePrev, e[q - 1])
    y = d[p] * d[p] - mu
    z = d[p] * e[p]

  for k in p ..< q:
    # Right Givens on cols (k, k+1)
    let (cV, sV, rV) = givens(y, z)
    if k > p:
      e[k - 1] = rV
    # Apply right Givens to [d[k], e[k]; 0, d[k+1]]:
    # new col k:   [ cV*d[k] + sV*e[k],  sV*d[k+1] ]
    # new col k+1: [-sV*d[k] + cV*e[k],  cV*d[k+1] ]
    let dk = d[k]
    let ek = e[k]
    let dk1 = d[k + 1]
    let b00 = cV * dk + sV * ek
    let b01 = -sV * dk + cV * ek
    let b10 = sV * dk1
    let b11 = cV * dk1
    applyGivensRows(addr vt[k * n], addr vt[(k + 1) * n], cint(n), cV, sV)

    # Left Givens on rows (k, k+1) to zero b10
    let (cU, sU, rU) = givens(b00, b10)
    d[k] = rU
    e[k] = cU * b01 + sU * b11
    d[k + 1] = -sU * b01 + cU * b11
    applyGivensRows(addr ut[k * m], addr ut[(k + 1) * m], cint(m), cU, sU)

    if k + 1 < q:
      let ek1 = e[k + 1]
      y = e[k]
      z = sU * ek1
      e[k + 1] = cU * ek1

proc golubKahanSvd*(aOrig: seq[float64], mOrig, nOrig: int): SvdResult =
  var bd = bidiagonalize(aOrig, mOrig, nOrig)
  let m = bd.m
  let n = bd.n
  let r = bd.r

  # If bidiagonalize transposed A (when mOrig < nOrig), note that bd.ut has shape (r x mOrig)
  # and bd.vt has shape (r x nOrig), and B = U^T A V still holds with d (len r) and e (len r-1)!
  # Wait: when mOrig < nOrig, B_bd = \tilde{U}^T A^T \tilde{V}, so B_bd^T = \tilde{V}^T A \tilde{U}
  # is LOWER bidiagonal unless we transpose B_bd!
  # Since U = \tilde{V} and V = \tilde{U}, our bidiagonalize swapped ut <-> vt, meaning
  # ut^T * A * vt = (V^T * A * U) = B_bd^T (lower bidiagonal)!
  # To keep B upper bidiagonal uniformly, we compute SVD of B_bd with (ut_bd, vt_bd) and swap U <-> V at the end!
  var workUt = if bd.transposed: bd.vt else: bd.ut
  var workVt = if bd.transposed: bd.ut else: bd.vt
  let workM = if bd.transposed: nOrig else: mOrig
  let workN = if bd.transposed: mOrig else: nOrig

  var d = bd.d
  var e = bd.e

  var smax = 0.0
  for i in 0 ..< r:
    if abs(d[i]) > smax: smax = abs(d[i])
  for i in 0 ..< (r - 1):
    if abs(e[i]) > smax: smax = abs(e[i])

  let eps = 2.220446049250313e-16
  let tol = 100.0 * eps
  let thresh = tol * smax

  var sweeps = 0
  var deflations = 0
  let maxSweeps = 75 * r

  var q = r - 1
  while q > 0:
    # Deflate negligible superdiagonal entries
    var p = q
    while p > 0:
      let scale = abs(d[p - 1]) + abs(d[p])
      if abs(e[p - 1]) <= tol * scale or abs(e[p - 1]) <= thresh:
        e[p - 1] = 0.0
        inc deflations
        break
      dec p

    if p == q:
      dec q
      continue

    # Check for zero diagonal in [p .. q]
    var zeroIdx = -1
    for k in p .. q:
      if abs(d[k]) <= thresh:
        d[k] = 0.0
        zeroIdx = k
        break

    if zeroIdx >= 0:
      if zeroIdx < q:
        zeroRowChase(d, e, workUt, workM, zeroIdx, q)
      else:
        zeroColChase(d, e, workVt, workN, p, q)
      continue

    inc sweeps
    if sweeps > maxSweeps:
      break

    # Use zero-shift Demmel-Kahan when bottom singular value estimate is tiny, else Wilkinson shift
    let useZeroShift = (abs(d[p]) * 1e3 < smax) and ((sweeps and 3) == 0)
    golubKahanStep(d, e, workUt, workVt, workM, workN, p, q, useZeroShift)

  if bd.transposed:
    swap(workUt, workVt)

  # Make all singular values non-negative
  for i in 0 ..< r:
    if d[i] < 0.0:
      d[i] = -d[i]
      let base = i * m
      for j in 0 ..< m:
        workUt[base + j] = -workUt[base + j]

  # Sort singular values descending (selection/insertion sort, r <= 64)
  for i in 0 ..< (r - 1):
    var best = i
    for j in (i + 1) ..< r:
      if d[j] > d[best]:
        best = j
    if best != i:
      swap(d[i], d[best])
      for col in 0 ..< m:
        swap(workUt[i * m + col], workUt[best * m + col])
      for col in 0 ..< n:
        swap(workVt[i * n + col], workVt[best * n + col])

  SvdResult(
    m: m,
    n: n,
    r: r,
    s: d,
    ut: workUt,
    vt: workVt,
    sweeps: sweeps,
    deflations: deflations
  )

proc verifySvdResiduals*(aOrig: seq[float64], svd: SvdResult): (float64, float64, float64) =
  ## Returns (relReconErr, orthoErrU, orthoErrV)
  let m = svd.m
  let n = svd.n
  let r = svd.r

  var aNorm2 = 0.0
  var diffNorm2 = 0.0
  for i in 0 ..< m:
    for j in 0 ..< n:
      let aij = aOrig[i * n + j]
      aNorm2 += aij * aij
      var rec = 0.0
      for k in 0 ..< r:
        rec += svd.ut[k * m + i] * svd.s[k] * svd.vt[k * n + j]
      let d = aij - rec
      diffNorm2 += d * d

  let relReconErr = sqrt(diffNorm2) / max(1.0, sqrt(aNorm2))

  var orthoU2 = 0.0
  for i in 0 ..< r:
    for j in i ..< r:
      let dot = dotTail(addr svd.ut[i * m], addr svd.ut[j * m], cint(m))
      let target = if i == j: 1.0 else: 0.0
      let err = dot - target
      orthoU2 += (if i == j: err * err else: 2.0 * err * err)

  var orthoV2 = 0.0
  for i in 0 ..< r:
    for j in i ..< r:
      let dot = dotTail(addr svd.vt[i * n], addr svd.vt[j * n], cint(n))
      let target = if i == j: 1.0 else: 0.0
      let err = dot - target
      orthoV2 += (if i == j: err * err else: 2.0 * err * err)

  (relReconErr, sqrt(orthoU2), sqrt(orthoV2))
