import std/math

proc rank1RowUpdate(row: ptr float64, col: ptr float64, length: cint, scale: float64) {.
  importc: "ldlt_rank1_row_update", cdecl.}

proc rank2RowUpdate(row: ptr float64, w1: ptr float64, w2: ptr float64, length: cint, l1: float64, l2: float64) {.
  importc: "ldlt_rank2_row_update", cdecl.}

proc dotTail(a: ptr float64, b: ptr float64, length: cint): float64 {.
  importc: "ldlt_dot_tail", cdecl.}

type
  LdltFactor* = object
    n*: int
    lMat*: seq[float64]     # n x n unit lower-triangular factor L
    d11*: seq[float64]      # diagonal entries D[k, k]
    d21*: seq[float64]      # subdiagonal entries D[k+1, k] for 2x2 blocks
    ipiv*: seq[int]         # >=0: 1x1 swap (k <-> ipiv[k]); <0: 2x2 swap (k+1 <-> -ipiv[k]-1)
    pivots1x1*: int
    pivots2x2*: int
    posInertia*: int
    negInertia*: int
    zeroInertia*: int

proc swapRowsAndCols(mat: var seq[float64], n, a, b: int) =
  if a == b:
    return
  for j in 0 ..< n:
    let tmp = mat[a * n + j]
    mat[a * n + j] = mat[b * n + j]
    mat[b * n + j] = tmp
  for i in 0 ..< n:
    let tmp = mat[i * n + a]
    mat[i * n + a] = mat[i * n + b]
    mat[i * n + b] = tmp

proc swapLPrefixRows(lMat: var seq[float64], n, a, b, cols: int) =
  if a == b:
    return
  for c in 0 ..< cols:
    let tmp = lMat[a * n + c]
    lMat[a * n + c] = lMat[b * n + c]
    lMat[b * n + c] = tmp

proc bunchKaufmanLdlt*(kOrig: seq[float64], n: int): LdltFactor =
  let alpha = (1.0 + sqrt(17.0)) / 8.0
  var aWork = kOrig
  var lMat = newSeq[float64](n * n)
  for i in 0 ..< n:
    lMat[i * n + i] = 1.0
  var d11 = newSeq[float64](n)
  var d21 = newSeq[float64](n)
  var ipiv = newSeq[int](n)

  var w1 = newSeq[float64](n)
  var w2 = newSeq[float64](n)
  var colBuf = newSeq[float64](n)

  var p1 = 0
  var p2 = 0
  var posEigs = 0
  var negEigs = 0
  var zeroEigs = 0

  var k = 0
  while k < n:
    let absakk = abs(aWork[k * n + k])
    var colmax = 0.0
    var imax = k
    for i in (k + 1) ..< n:
      let v = abs(aWork[i * n + k])
      if v > colmax:
        colmax = v
        imax = i

    var kstep = 1
    var kp = k

    if max(absakk, colmax) == 0.0:
      ipiv[k] = k
      d11[k] = 0.0
      zeroEigs += 1
      p1 += 1
      k += 1
      continue

    if absakk >= alpha * colmax:
      kstep = 1
      kp = k
    else:
      var rmax = 0.0
      for j in k ..< n:
        if j != imax:
          let v = abs(aWork[imax * n + j])
          if v > rmax:
            rmax = v
      if absakk * rmax >= alpha * colmax * colmax:
        kstep = 1
        kp = k
      elif abs(aWork[imax * n + imax]) >= alpha * rmax:
        kstep = 1
        kp = imax
      else:
        kstep = 2
        kp = imax

    let kk = k + kstep - 1
    if kp != kk:
      swapRowsAndCols(aWork, n, kk, kp)
      swapLPrefixRows(lMat, n, kk, kp, k)

    if kstep == 1:
      ipiv[k] = kp
      p1 += 1
      let d = aWork[k * n + k]
      d11[k] = d
      if d > 1e-13:
        posEigs += 1
      elif d < -1e-13:
        negEigs += 1
      else:
        zeroEigs += 1

      if abs(d) > 1e-15 and k + 1 < n:
        let trailLen = cint(n - (k + 1))
        for j in (k + 1) ..< n:
          colBuf[j] = aWork[j * n + k]
        for i in (k + 1) ..< n:
          let lik = colBuf[i] / d
          lMat[i * n + k] = lik
          let rowOff = i * n + (k + 1)
          rank1RowUpdate(addr aWork[rowOff], addr colBuf[k + 1], trailLen, lik)
      k += 1
    else:
      ipiv[k] = -(kp + 1)
      ipiv[k + 1] = -(kp + 1)
      p2 += 1

      let b11 = aWork[k * n + k]
      let b21 = aWork[(k + 1) * n + k]
      let b22 = aWork[(k + 1) * n + (k + 1)]
      d11[k] = b11
      d21[k] = b21
      d11[k + 1] = b22

      # Inertia of 2x2 symmetric matrix via trace and determinant
      let det = b11 * b22 - b21 * b21
      let tr = b11 + b22
      if det < 0.0:
        posEigs += 1
        negEigs += 1
      elif det > 0.0:
        if tr > 0.0:
          posEigs += 2
        else:
          negEigs += 2
      else:
        zeroEigs += 1
        if tr > 0.0:
          posEigs += 1
        elif tr < 0.0:
          negEigs += 1
        else:
          zeroEigs += 1

      if abs(det) > 1e-18 and k + 2 < n:
        let invDet = 1.0 / det
        let trailLen = cint(n - (k + 2))
        for i in (k + 2) ..< n:
          w1[i] = aWork[i * n + k]
          w2[i] = aWork[i * n + (k + 1)]
        for i in (k + 2) ..< n:
          let a1 = w1[i]
          let a2 = w2[i]
          let l1 = (b22 * a1 - b21 * a2) * invDet
          let l2 = (-b21 * a1 + b11 * a2) * invDet
          lMat[i * n + k] = l1
          lMat[i * n + (k + 1)] = l2
          let rowOff = i * n + (k + 2)
          rank2RowUpdate(addr aWork[rowOff], addr w1[k + 2], addr w2[k + 2], trailLen, l1, l2)
      k += 2

  result = LdltFactor(
    n: n,
    lMat: lMat,
    d11: d11,
    d21: d21,
    ipiv: ipiv,
    pivots1x1: p1,
    pivots2x2: p2,
    posInertia: posEigs,
    negInertia: negEigs,
    zeroInertia: zeroEigs
  )

proc solveLdlt*(fac: LdltFactor, b: seq[float64]): seq[float64] =
  let n = fac.n
  var y = b

  # 1. Apply P forward and collect step list for reverse P^T
  var stepStarts: seq[int] = @[]
  var k = 0
  while k < n:
    stepStarts.add(k)
    let p = fac.ipiv[k]
    if p >= 0:
      if p != k:
        let tmp = y[k]
        y[k] = y[p]
        y[p] = tmp
      k += 1
    else:
      let kp = -p - 1
      if kp != k + 1:
        let tmp = y[k + 1]
        y[k + 1] = y[kp]
        y[kp] = tmp
      k += 2

  # 2. Forward solve L * z = P*b
  for i in 1 ..< n:
    let dotVal = dotTail(addr fac.lMat[i * n], addr y[0], cint(i))
    y[i] -= dotVal

  # 3. Block-diagonal solve D * w = z
  k = 0
  while k < n:
    if fac.ipiv[k] >= 0:
      let d = fac.d11[k]
      if abs(d) > 1e-15:
        y[k] /= d
      k += 1
    else:
      let b11 = fac.d11[k]
      let b21 = fac.d21[k]
      let b22 = fac.d11[k + 1]
      let det = b11 * b22 - b21 * b21
      if abs(det) > 1e-18:
        let invDet = 1.0 / det
        let z0 = y[k]
        let z1 = y[k + 1]
        y[k] = (b22 * z0 - b21 * z1) * invDet
        y[k + 1] = (-b21 * z0 + b11 * z1) * invDet
      k += 2

  # 4. Backward solve L^T * u = w
  for i in countdown(n - 1, 0):
    var sum = 0.0
    for j in (i + 1) ..< n:
      sum += fac.lMat[j * n + i] * y[j]
    y[i] -= sum

  # 5. Apply P^T in reverse step order
  for sIdx in countdown(stepStarts.len - 1, 0):
    let ks = stepStarts[sIdx]
    let p = fac.ipiv[ks]
    if p >= 0:
      if p != ks:
        let tmp = y[ks]
        y[ks] = y[p]
        y[p] = tmp
    else:
      let kp = -p - 1
      if kp != ks + 1:
        let tmp = y[ks + 1]
        y[ks + 1] = y[kp]
        y[kp] = tmp

  result = y

proc relativeResidual*(kMat: seq[float64], x: seq[float64], b: seq[float64], n: int): float64 =
  var res2 = 0.0
  var b2 = 0.0
  for i in 0 ..< n:
    let kx = dotTail(addr kMat[i * n], addr x[0], cint(n))
    let diff = kx - b[i]
    res2 += diff * diff
    b2 += b[i] * b[i]
  if b2 == 0.0:
    return sqrt(res2)
  sqrt(res2) / sqrt(b2)
