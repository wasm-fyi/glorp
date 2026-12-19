import std/math

proc axpyF64*(y: ptr float64, x: ptr float64, length: cint, alpha: float64) {.
  importc: "gk_axpy_f64", cdecl.}

proc applyGivensRows*(r0: ptr float64, r1: ptr float64, length: cint, c: float64, s: float64) {.
  importc: "gk_apply_givens_rows", cdecl.}

proc dotTail*(a: ptr float64, b: ptr float64, length: cint): float64 {.
  importc: "gk_dot_tail", cdecl.}

proc norm2Tail*(a: ptr float64, length: cint): float64 {.
  importc: "gk_norm2_tail", cdecl.}

type
  BidiagResult* = object
    m*: int
    n*: int
    r*: int
    transposed*: bool
    d*: seq[float64]    # diagonal length r
    e*: seq[float64]    # superdiagonal length r-1 (upper bidiagonal)
    ut*: seq[float64]   # U^T stored as r x m row-major
    vt*: seq[float64]   # V^T stored as r x n row-major

proc householderVec(x: var seq[float64], len: int): (float64, float64) =
  ## Computes Householder vector v (with v[0] = 1.0 stored in x[0..len-1]) and tau
  ## such that (I - tau * v * v^T) * x_orig = [beta, 0, ..., 0]^T.
  if len <= 0:
    return (0.0, 0.0)
  let x0 = x[0]
  if len == 1:
    return (0.0, x0)
  let sigma = norm2Tail(addr x[1], cint(len - 1))
  if sigma == 0.0:
    return (0.0, x0)
  let normX = sqrt(x0 * x0 + sigma)
  let v0 = if x0 <= 0.0: x0 - normX else: -sigma / (x0 + normX)
  let v0Sq = v0 * v0
  let tau = (2.0 * v0Sq) / (sigma + v0Sq)
  let invV0 = 1.0 / v0
  x[0] = 1.0
  for i in 1 ..< len:
    x[i] *= invV0
  let beta = normX
  (tau, beta)

proc bidiagonalize*(aOrig: seq[float64], mOrig, nOrig: int): BidiagResult =
  ## Transforms A (mOrig x nOrig) to upper bidiagonal B = U^T A V (or B = V^T A^T U if m < n)
  ## returning U^T (r x mOrig) and V^T (r x nOrig) with r = min(mOrig, nOrig).
  var transposed = false
  var m = mOrig
  var n = nOrig
  var aWork: seq[float64]
  if mOrig < nOrig:
    transposed = true
    m = nOrig
    n = mOrig
    aWork = newSeq[float64](m * n)
    for i in 0 ..< mOrig:
      for j in 0 ..< nOrig:
        aWork[j * n + i] = aOrig[i * nOrig + j]
  else:
    aWork = aOrig

  let r = n
  var d = newSeq[float64](r)
  var e = newSeq[float64](if r > 1: r - 1 else: 0)
  var betaU = newSeq[float64](r)
  var betaV = newSeq[float64](if r > 2: r - 2 else: 0)

  var colBuf = newSeq[float64](m)
  var rowBuf = newSeq[float64](n)
  var wBuf = newSeq[float64](max(m, n))

  for k in 0 ..< r:
    # 1. Left Householder on column k, rows k .. m-1
    let colLen = m - k
    for i in 0 ..< colLen:
      colBuf[i] = aWork[(k + i) * n + k]
    let (tauU, diagVal) = householderVec(colBuf, colLen)
    d[k] = diagVal
    betaU[k] = tauU
    aWork[k * n + k] = 1.0
    for i in 1 ..< colLen:
      aWork[(k + i) * n + k] = colBuf[i]

    if tauU != 0.0 and k + 1 < n:
      # Apply (I - tauU * v * v^T) from left to A[k..m-1, k+1..n-1]
      for j in (k + 1) ..< n:
        var s = 0.0
        for i in 0 ..< colLen:
          s += colBuf[i] * aWork[(k + i) * n + j]
        wBuf[j] = tauU * s
      for i in 0 ..< colLen:
        let vi = colBuf[i]
        let rowIdx = (k + i) * n
        for j in (k + 1) ..< n:
          aWork[rowIdx + j] -= vi * wBuf[j]

    # 2. Right Householder on row k, cols k+1 .. n-1
    if k + 2 < n:
      let rowLen = n - (k + 1)
      for j in 0 ..< rowLen:
        rowBuf[j] = aWork[k * n + (k + 1 + j)]
      let (tauV, superVal) = householderVec(rowBuf, rowLen)
      e[k] = superVal
      betaV[k] = tauV
      for j in 0 ..< rowLen:
        aWork[k * n + (k + 1 + j)] = rowBuf[j]

      if tauV != 0.0:
        for i in (k + 1) ..< m:
          let s = dotTail(addr aWork[i * n + (k + 1)], addr rowBuf[0], cint(rowLen))
          axpyF64(addr aWork[i * n + (k + 1)], addr rowBuf[0], cint(rowLen), -tauV * s)
    elif k + 1 < n:
      e[k] = aWork[k * n + (k + 1)]

  # Backward accumulation of U (m x r), stored as ut (r x m) so each column of U is contiguous
  var uMat = newSeq[float64](m * r)
  for i in 0 ..< r:
    uMat[i * r + i] = 1.0

  for k in countdown(r - 1, 0):
    let tauU = betaU[k]
    let colLen = m - k
    for i in 0 ..< colLen:
      colBuf[i] = if i == 0: 1.0 else: aWork[(k + i) * n + k]
    if tauU != 0.0:
      for j in k ..< r:
        var s = 0.0
        for i in 0 ..< colLen:
          s += colBuf[i] * uMat[(k + i) * r + j]
        wBuf[j] = tauU * s
      for i in 0 ..< colLen:
        let vi = colBuf[i]
        let rowIdx = (k + i) * r
        for j in k ..< r:
          uMat[rowIdx + j] -= vi * wBuf[j]

  var ut = newSeq[float64](r * m)
  for i in 0 ..< m:
    for j in 0 ..< r:
      ut[j * m + i] = uMat[i * r + j]

  # Backward accumulation of V (n x r), stored as vt (r x n)
  var vt = newSeq[float64](r * n)
  for i in 0 ..< r:
    vt[i * n + i] = 1.0

  if r >= 3:
    for k in countdown(r - 3, 0):
      let tauV = betaV[k]
      if tauV != 0.0:
        let rowLen = n - (k + 1)
        for j in 0 ..< rowLen:
          rowBuf[j] = if j == 0: 1.0 else: aWork[k * n + (k + 1 + j)]
        # Since V = H_0 * ... * H_{r-3} and H_k is symmetric, applying H_k from left to V[k+1..n-1, k+1..r-1]
        # is applying H_k to rows k+1..r-1 of V^T along cols k+1..n-1!
        for j in (k + 1) ..< r:
          let s = dotTail(addr vt[j * n + (k + 1)], addr rowBuf[0], cint(rowLen))
          axpyF64(addr vt[j * n + (k + 1)], addr rowBuf[0], cint(rowLen), -tauV * s)

  if transposed:
    result = BidiagResult(
      m: mOrig,
      n: nOrig,
      r: r,
      transposed: true,
      d: d,
      e: e,
      ut: vt,
      vt: ut
    )
  else:
    result = BidiagResult(
      m: mOrig,
      n: nOrig,
      r: r,
      transposed: false,
      d: d,
      e: e,
      ut: ut,
      vt: vt
    )
