import std/math
import std/algorithm

proc simd_dot_f64(a, b: ptr float64, n: int32): float64 {.importc.}
proc simd_axpy_f64(y: ptr float64, alpha: float64, x: ptr float64, n: int32) {.importc.}
proc simd_scale_f64(x: ptr float64, scale: float64, n: int32) {.importc.}
proc simd_csr_spmv_f64(
  row_ptr: ptr int32,
  col_idx: ptr int32,
  vals: ptr float64,
  x: ptr float64,
  y: ptr float64,
  n: int32
) {.importc.}

type
  WeightedEdge* = object
    u*, v*: int32
    w*: float64

  LaplacianCSR* = object
    n*: int
    rowPtr*: seq[int32]
    colIdx*: seq[int32]
    adjVals*: seq[float64]    # original edge weights w_uv
    lsymVals*: seq[float64]   # normalized Laplacian L_sym = I - D^-1/2 A D^-1/2
    deg*: seq[float64]        # weighted degree d_u
    invSqrtDeg*: seq[float64] # d_u^-1/2
    totalVol*: float64

  BisectResult* = object
    lambda2*: float64
    residualNorm*: float64
    bestNcut*: float64
    medianNcut*: float64
    bestConductance*: float64
    cutEdges*: int
    leftSize*: int
    rightSize*: int
    side*: seq[uint8]
    fiedler*: seq[float64]

proc buildLaplacianCSR*(n: int, edges: openArray[WeightedEdge]): LaplacianCSR =
  var deg = newSeq[float64](n)
  var counts = newSeq[int32](n)
  for e in edges:
    if e.u != e.v and e.w > 0.0:
      counts[e.u] += 1
      counts[e.v] += 1
      deg[e.u] += e.w
      deg[e.v] += e.w

  # Diagonal entry per vertex + 2*m off-diagonal entries
  var rowPtr = newSeq[int32](n + 1)
  var off: int32 = 0
  for i in 0 ..< n:
    rowPtr[i] = off
    off += counts[i] + 1 # +1 for self diagonal
  rowPtr[n] = off

  let nnz = int(off)
  var colIdx = newSeq[int32](nnz)
  var adjVals = newSeq[float64](nnz)
  var lsymVals = newSeq[float64](nnz)

  var cursor = newSeq[int32](n)
  for i in 0 ..< n:
    let p = rowPtr[i]
    colIdx[p] = int32(i)
    adjVals[p] = 0.0
    lsymVals[p] = 1.0
    cursor[i] = p + 1

  var invSqrtDeg = newSeq[float64](n)
  var totalVol = 0.0
  for i in 0 ..< n:
    totalVol += deg[i]
    invSqrtDeg[i] = if deg[i] > 1e-12: 1.0 / sqrt(deg[i]) else: 0.0

  for e in edges:
    if e.u != e.v and e.w > 0.0:
      let u = int(e.u)
      let v = int(e.v)
      let lval = -e.w * invSqrtDeg[u] * invSqrtDeg[v]

      let pu = cursor[u]
      cursor[u] = pu + 1
      colIdx[pu] = int32(v)
      adjVals[pu] = e.w
      lsymVals[pu] = lval

      let pv = cursor[v]
      cursor[v] = pv + 1
      colIdx[pv] = int32(u)
      adjVals[pv] = e.w
      lsymVals[pv] = lval

  LaplacianCSR(
    n: n,
    rowPtr: rowPtr,
    colIdx: colIdx,
    adjVals: adjVals,
    lsymVals: lsymVals,
    deg: deg,
    invSqrtDeg: invSqrtDeg,
    totalVol: totalVol,
  )

proc pythag(a, b: float64): float64 {.inline.} =
  let aa = abs(a)
  let bb = abs(b)
  if aa > bb:
    let r = bb / aa
    aa * sqrt(1.0 + r * r)
  elif bb == 0.0:
    0.0
  else:
    let r = aa / bb
    bb * sqrt(1.0 + r * r)

# Symmetric tridiagonal QL eigensolver (tqli style) for m x m tridiagonal matrix.
proc solveTridiagonalQL(
  d_in: openArray[float64],
  e_in: openArray[float64],
  m: int
): tuple[evals: seq[float64], evecs: seq[float64]] =
  var d = @d_in
  var e = newSeq[float64](m)
  for i in 0 ..< m - 1:
    e[i] = e_in[i]
  e[m - 1] = 0.0

  var z = newSeq[float64](m * m)
  for i in 0 ..< m:
    z[i * m + i] = 1.0

  for l in 0 ..< m:
    var iter = 0
    while true:
      var mIdx = l
      while mIdx < m - 1:
        let dd = abs(d[mIdx]) + abs(d[mIdx + 1])
        if abs(e[mIdx]) + dd == dd or abs(e[mIdx]) < 1e-14:
          break
        mIdx += 1
      if mIdx == l:
        break
      iter += 1
      if iter > 60:
        break

      var g = (d[l + 1] - d[l]) / (2.0 * e[l])
      var r = pythag(g, 1.0)
      g = d[mIdx] - d[l] + e[l] / (g + (if g >= 0.0: r else: -r))
      var s = 1.0
      var c = 1.0
      var p = 0.0

      var i = mIdx - 1
      while i >= l:
        var f = s * e[i]
        let b = c * e[i]
        r = pythag(f, g)
        e[i + 1] = r
        if r == 0.0:
          d[i + 1] -= p
          e[mIdx] = 0.0
          break
        s = f / r
        c = g / r
        g = d[i + 1] - p
        r = (d[i] - g) * s + 2.0 * c * b
        p = s * r
        d[i + 1] = g + p
        g = c * r - b
        for k in 0 ..< m:
          f = z[k * m + i + 1]
          z[k * m + i + 1] = s * z[k * m + i] + c * f
          z[k * m + i] = c * z[k * m + i] - s * f
        i -= 1

      if r == 0.0 and i >= l:
        continue
      d[l] -= p
      e[l] = g
      e[mIdx] = 0.0

  # Sort eigenvalues ascending and reorder columns of z accordingly
  var order = newSeq[int](m)
  for i in 0 ..< m: order[i] = i
  for i in 1 ..< m:
    let key = order[i]
    var j = i - 1
    while j >= 0 and d[order[j]] > d[key]:
      order[j + 1] = order[j]
      j -= 1
    order[j + 1] = key

  var evals = newSeq[float64](m)
  var evecs = newSeq[float64](m * m)
  for j in 0 ..< m:
    let srcCol = order[j]
    evals[j] = d[srcCol]
    for r in 0 ..< m:
      evecs[r * m + j] = z[r * m + srcCol]

  (evals, evecs)

proc lanczosFiedlerBisect*(lap: LaplacianCSR, maxIter: int = 48): BisectResult =
  let n = lap.n
  let mMax = min(maxIter, n - 1)

  # Nullspace vector v0 = D^(1/2) * 1 / ||D^(1/2) * 1||_2
  var v0 = newSeq[float64](n)
  for i in 0 ..< n:
    v0[i] = sqrt(lap.deg[i])
  let v0Norm = sqrt(simd_dot_f64(addr v0[0], addr v0[0], int32(n)))
  if v0Norm > 0.0:
    simd_scale_f64(addr v0[0], 1.0 / v0Norm, int32(n))

  # Deterministic initial vector orthogonal to v0
  var q0 = newSeq[float64](n)
  var rng = 0x517CC1B727220A95'u64
  for i in 0 ..< n:
    rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
    let u = float64((rng shr 33) and 0x7FFFFFFF'u64) / float64(0x7FFFFFFF'u64)
    q0[i] = u - 0.5

  let proj0 = simd_dot_f64(addr q0[0], addr v0[0], int32(n))
  simd_axpy_f64(addr q0[0], -proj0, addr v0[0], int32(n))
  let q0Norm = sqrt(simd_dot_f64(addr q0[0], addr q0[0], int32(n)))
  simd_scale_f64(addr q0[0], 1.0 / q0Norm, int32(n))

  var qBasis = newSeq[seq[float64]](mMax + 1)
  qBasis[0] = q0
  var alphas = newSeq[float64](mMax)
  var betas = newSeq[float64](mMax)
  var w = newSeq[float64](n)

  var actualM = 0
  for j in 0 ..< mMax:
    simd_csr_spmv_f64(
      addr lap.rowPtr[0],
      addr lap.colIdx[0],
      addr lap.lsymVals[0],
      addr qBasis[j][0],
      addr w[0],
      int32(n)
    )
    if j > 0:
      simd_axpy_f64(addr w[0], -betas[j - 1], addr qBasis[j - 1][0], int32(n))

    let a_j = simd_dot_f64(addr qBasis[j][0], addr w[0], int32(n))
    alphas[j] = a_j
    simd_axpy_f64(addr w[0], -a_j, addr qBasis[j][0], int32(n))

    # Full reorthogonalization against nullspace v0 and all Krylov vectors q_0..q_j
    for pass in 0 ..< 2:
      let pv = simd_dot_f64(addr w[0], addr v0[0], int32(n))
      simd_axpy_f64(addr w[0], -pv, addr v0[0], int32(n))
      for k in 0 .. j:
        let pk = simd_dot_f64(addr w[0], addr qBasis[k][0], int32(n))
        simd_axpy_f64(addr w[0], -pk, addr qBasis[k][0], int32(n))

    let b_j = sqrt(simd_dot_f64(addr w[0], addr w[0], int32(n)))
    actualM = j + 1
    if b_j < 1e-11 or j + 1 == mMax:
      break
    betas[j] = b_j
    var qNext = newSeq[float64](n)
    for i in 0 ..< n:
      qNext[i] = w[i] / b_j
    qBasis[j + 1] = qNext

  let (evals, evecs) = solveTridiagonalQL(alphas[0 ..< actualM], betas[0 ..< actualM], actualM)

  # Pick smallest positive eigenvalue (> 1e-7)
  var targetCol = 0
  for c in 0 ..< actualM:
    if evals[c] > 1e-7:
      targetCol = c
      break
  let lambda2 = evals[targetCol]

  # Reconstruct normalized Laplacian eigenvector u = Q * y
  var uVec = newSeq[float64](n)
  for k in 0 ..< actualM:
    let coeff = evecs[k * actualM + targetCol]
    simd_axpy_f64(addr uVec[0], coeff, addr qBasis[k][0], int32(n))

  # Compute residual ||L_sym * u - lambda2 * u||_2
  var lu = newSeq[float64](n)
  simd_csr_spmv_f64(
    addr lap.rowPtr[0],
    addr lap.colIdx[0],
    addr lap.lsymVals[0],
    addr uVec[0],
    addr lu[0],
    int32(n)
  )
  simd_axpy_f64(addr lu[0], -lambda2, addr uVec[0], int32(n))
  let resNorm = sqrt(simd_dot_f64(addr lu[0], addr lu[0], int32(n)))

  # Generalized Fiedler vector x = D^-1/2 * u
  var fiedler = newSeq[float64](n)
  for i in 0 ..< n:
    fiedler[i] = uVec[i] * lap.invSqrtDeg[i]
  # Fix sign canonically by first non-zero large coordinate
  if fiedler[0] < 0.0:
    simd_scale_f64(addr fiedler[0], -1.0, int32(n))

  # Sort vertices by Fiedler value ascending and run sweep cut
  var perm = newSeq[int32](n)
  for i in 0 ..< n: perm[i] = int32(i)
  perm.sort(proc (a, b: int32): int =
    if fiedler[a] < fiedler[b]: -1
    elif fiedler[a] > fiedler[b]: 1
    else: cmp(a, b)
  )

  var inS = newSeq[bool](n)
  var volS = 0.0
  var cutW = 0.0
  var bestNcut = 1e30
  var medianNcut = 1e30
  var bestCond = 1e30
  var bestSplit = n div 2
  var bestCutEdges = 0

  for idx in 0 ..< n - 1:
    let u = int(perm[idx])
    inS[u] = true
    volS += lap.deg[u]
    # Update boundary cut weight across neighbors of u
    for p in lap.rowPtr[u] + 1 ..< lap.rowPtr[u + 1]:
      let v = int(lap.colIdx[p])
      let wEdge = lap.adjVals[p]
      if inS[v]:
        cutW -= wEdge
      else:
        cutW += wEdge

    let volBar = lap.totalVol - volS
    if volS > 1e-12 and volBar > 1e-12:
      let ncut = cutW * (1.0 / volS + 1.0 / volBar)
      let cond = cutW / min(volS, volBar)
      if idx + 1 == n div 2:
        medianNcut = ncut
      if ncut < bestNcut:
        bestNcut = ncut
        bestCond = cond
        bestSplit = idx + 1

  var side = newSeq[uint8](n)
  for i in 0 ..< bestSplit:
    side[perm[i]] = 1'u8
  for u in 0 ..< n:
    if side[u] == 1'u8:
      for p in lap.rowPtr[u] + 1 ..< lap.rowPtr[u + 1]:
        let v = int(lap.colIdx[p])
        if side[v] == 0'u8:
          bestCutEdges += 1

  BisectResult(
    lambda2: lambda2,
    residualNorm: resNorm,
    bestNcut: bestNcut,
    medianNcut: medianNcut,
    bestConductance: bestCond,
    cutEdges: bestCutEdges,
    leftSize: bestSplit,
    rightSize: n - bestSplit,
    side: side,
    fiedler: fiedler,
  )
