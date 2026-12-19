import sparse_obs

proc svt_simd_dot_f64*(a, b: ptr float64, n: int32): float64 {.importc.}
proc svt_simd_norm2_sq_f64*(a: ptr float64, n: int32): float64 {.importc.}
proc svt_simd_axpy_f64*(y, x: ptr float64, alpha: float64, n: int32) {.importc.}
proc svt_simd_scale_f64*(x: ptr float64, alpha: float64, n: int32) {.importc.}
proc svt_simd_givens_f64*(p, q: ptr float64, c, s: float64, n: int32) {.importc.}
proc svt_simd_csr_matvec_f64*(
  rowPtr, colIdx: ptr int32,
  vals, x, y: ptr float64,
  m: int32
) {.importc.}
proc svt_simd_csr_matvec_t_f64*(
  rowPtr, colIdx: ptr int32,
  vals, x, y: ptr float64,
  m, n: int32
) {.importc.}

proc cSqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc cFabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

proc jacobiSvdDense*(
    aColMajor: seq[float64],
    m, n: int32,
    uOut: var seq[float64],
    sOut: var seq[float64],
    vOut: var seq[float64],
    maxSweeps: int32 = 16
) =
  ## One-sided Jacobi SVD of m x n matrix A (stored column-major).
  ## Produces U (m x n, col-major), s (n, descending), V (n x n, col-major).
  let mm = int(m)
  let nn = int(n)
  uOut = aColMajor
  vOut.setLen(nn * nn)
  sOut.setLen(nn)
  for i in 0 ..< nn * nn:
    vOut[i] = 0.0
  for j in 0 ..< nn:
    vOut[j * nn + j] = 1.0

  for sweep in 0 ..< maxSweeps:
    var converged = true
    for p in 0 ..< nn - 1:
      let up = addr uOut[p * mm]
      let vp = addr vOut[p * nn]
      for q in p + 1 ..< nn:
        let uq = addr uOut[q * mm]
        let vq = addr vOut[q * nn]
        let app = svt_simd_norm2_sq_f64(up, m)
        let aqq = svt_simd_norm2_sq_f64(uq, m)
        let apq = svt_simd_dot_f64(up, uq, m)
        let tol = 1e-13 * cSqrt(app * aqq)
        if cFabs(apq) > tol and cFabs(apq) > 1e-30:
          converged = false
          let tau = (aqq - app) / (2.0 * apq)
          let absTau = cFabs(tau)
          let t =
            if tau >= 0.0: 1.0 / (absTau + cSqrt(1.0 + tau * tau))
            else: -1.0 / (absTau + cSqrt(1.0 + tau * tau))
          let c = 1.0 / cSqrt(1.0 + t * t)
          let s = t * c
          # Givens rotation on U columns p, q: (p' = c*p - s*q, q' = s*p + c*q)
          # svt_simd_givens_f64 computes p' = c*p + s*q, q' = -s*p + c*q -> pass -s
          svt_simd_givens_f64(up, uq, c, -s, m)
          svt_simd_givens_f64(vp, vq, c, -s, n)
    if converged:
      break

  for j in 0 ..< nn:
    let uj = addr uOut[j * mm]
    let norm = cSqrt(svt_simd_norm2_sq_f64(uj, m))
    sOut[j] = norm
    if norm > 1e-15:
      svt_simd_scale_f64(uj, 1.0 / norm, m)
    else:
      for i in 0 ..< mm:
        uOut[j * mm + i] = 0.0

  # Sort singular values descending (simple selection sort, nn is small)
  for i in 0 ..< nn - 1:
    var best = i
    for j in i + 1 ..< nn:
      if sOut[j] > sOut[best]:
        best = j
    if best != i:
      swap(sOut[i], sOut[best])
      for r in 0 ..< mm:
        swap(uOut[i * mm + r], uOut[best * mm + r])
      for r in 0 ..< nn:
        swap(vOut[i * nn + r], vOut[best * nn + r])

proc makeOrthogonalRestart(basis: seq[float64], dim, count: int32, dst: ptr float64, seedOffset: int32) =
  let d = int(dim)
  let dstArr = cast[ptr UncheckedArray[float64]](dst)
  for i in 0 ..< d:
    let phase = ((i * 37 + int(seedOffset) * 19 + 7) mod 29) - 14
    dstArr[i] = float64(phase) * 0.1 + 0.01 * float64((i + int(seedOffset)) and 3)
  for pass in 0 ..< 2:
    for p in 0 ..< int(count):
      let bp = unsafeAddr basis[p * d]
      let dot = svt_simd_dot_f64(bp, dst, dim)
      svt_simd_axpy_f64(dst, bp, -dot, dim)
  let norm = cSqrt(svt_simd_norm2_sq_f64(dst, dim))
  if norm > 1e-15:
    svt_simd_scale_f64(dst, 1.0 / norm, dim)

proc lanczosTopKSvd*(
    obs: SparseObs,
    kRequest: int32,
    krylovDim: int32,
    uOut: var seq[float64],
    sOut: var seq[float64],
    vOut: var seq[float64]
) =
  ## Golub-Kahan-Lanczos bidiagonalization with double-MGS reorthogonalization
  ## on sparse matrix Y (obs.yVals) -> top-kRequest singular triplets (U, S, V).
  let m = obs.m
  let n = obs.n
  let mm = int(m)
  let nn = int(n)
  let minDim = if m < n: m else: n
  let b = if krylovDim > minDim: minDim else: krylovDim
  let bb = int(b)
  let kKeep = if kRequest > b: b else: kRequest

  var uLanczos = newSeq[float64](mm * bb)
  var vLanczos = newSeq[float64](nn * bb)
  var alpha = newSeq[float64](bb)
  var beta = newSeq[float64](bb)

  # Deterministic unit starting vector v_0
  for j in 0 ..< nn:
    vLanczos[j] = 1.0 + 0.25 * float64(((j * 13 + 5) mod 7) - 3)
  let v0Norm = cSqrt(svt_simd_norm2_sq_f64(addr vLanczos[0], n))
  svt_simd_scale_f64(addr vLanczos[0], 1.0 / v0Norm, n)

  let rowPtr = unsafeAddr obs.rowPtr[0]
  let colIdx = unsafeAddr obs.colIdx[0]
  let yVals = unsafeAddr obs.yVals[0]

  for j in 0 ..< bb:
    let uj = addr uLanczos[j * mm]
    let vj = addr vLanczos[j * nn]

    # u_j = Y * v_j - beta_{j-1} * u_{j-1}
    svt_simd_csr_matvec_f64(rowPtr, colIdx, yVals, vj, uj, m)
    if j > 0:
      svt_simd_axpy_f64(uj, addr uLanczos[(j - 1) * mm], -beta[j - 1], m)

    # Double modified Gram-Schmidt reorthogonalization on u_j
    for pass in 0 ..< 2:
      for p in 0 ..< j:
        let up = addr uLanczos[p * mm]
        let dot = svt_simd_dot_f64(up, uj, m)
        svt_simd_axpy_f64(uj, up, -dot, m)

    var a = cSqrt(svt_simd_norm2_sq_f64(uj, m))
    if a < 1e-12:
      a = 0.0
      makeOrthogonalRestart(uLanczos, m, int32(j), uj, int32(j + 1))
    else:
      svt_simd_scale_f64(uj, 1.0 / a, m)
    alpha[j] = a

    if j + 1 < bb:
      let vj1 = addr vLanczos[(j + 1) * nn]
      # v_{j+1} = Y^T * u_j - alpha_j * v_j
      svt_simd_csr_matvec_t_f64(rowPtr, colIdx, yVals, uj, vj1, m, n)
      svt_simd_axpy_f64(vj1, vj, -a, n)

      # Double MGS reorthogonalization on v_{j+1}
      for pass in 0 ..< 2:
        for p in 0 .. j:
          let vp = addr vLanczos[p * nn]
          let dot = svt_simd_dot_f64(vp, vj1, n)
          svt_simd_axpy_f64(vj1, vp, -dot, n)

      var bVal = cSqrt(svt_simd_norm2_sq_f64(vj1, n))
      if bVal < 1e-12:
        bVal = 0.0
        makeOrthogonalRestart(vLanczos, n, int32(j + 1), vj1, int32(j + 101))
      else:
        svt_simd_scale_f64(vj1, 1.0 / bVal, n)
      beta[j] = bVal

  # Build b x b upper bidiagonal matrix B (column-major)
  var bMat = newSeq[float64](bb * bb)
  for j in 0 ..< bb:
    bMat[j * bb + j] = alpha[j]
    if j + 1 < bb:
      bMat[(j + 1) * bb + j] = beta[j]

  var pMat, sB, qMat: seq[float64]
  jacobiSvdDense(bMat, b, b, pMat, sB, qMat, 20)

  # Lift top kKeep singular triplets: U_k = U_lanczos * P_{:, 0..kKeep-1}, V_k = V_lanczos * Q_{:, 0..kKeep-1}
  let kk = int(kKeep)
  uOut.setLen(mm * kk)
  vOut.setLen(nn * kk)
  sOut.setLen(kk)

  for r in 0 ..< kk:
    sOut[r] = sB[r]
    let ur = addr uOut[r * mm]
    let vr = addr vOut[r * nn]
    for i in 0 ..< mm:
      uOut[r * mm + i] = 0.0
    for i in 0 ..< nn:
      vOut[r * nn + i] = 0.0
    for j in 0 ..< bb:
      let pjr = pMat[r * bb + j]
      let qjr = qMat[r * bb + j]
      if cFabs(pjr) > 1e-18:
        svt_simd_axpy_f64(ur, addr uLanczos[j * mm], pjr, m)
      if cFabs(qjr) > 1e-18:
        svt_simd_axpy_f64(vr, addr vLanczos[j * nn], qjr, n)
