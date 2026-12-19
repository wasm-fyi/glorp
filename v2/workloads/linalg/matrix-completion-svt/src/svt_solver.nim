import sparse_obs, svd_core

type
  SvtResult* = object
    iters*: int32
    finalRank*: int32
    relObsErr*: float64
    testRmse*: float64
    nuclearNorm*: float64
    sigma0*: float64
    sigmaLast*: float64
    uFact*: seq[float64]
    sFact*: seq[float64]
    vFact*: seq[float64]

proc denseTopSigma*(obs: SparseObs): float64 =
  ## Estimate spectral norm ||P_Omega(M)||_2 via 12 power iterations using SIMD CSR SpMV.
  let m = obs.m
  let n = obs.n
  var x = newSeq[float64](int(n))
  var y = newSeq[float64](int(m))
  for j in 0 ..< int(n):
    x[j] = 1.0
  let xn = cSqrt(svt_simd_norm2_sq_f64(addr x[0], n))
  svt_simd_scale_f64(addr x[0], 1.0 / xn, n)

  let rowPtr = unsafeAddr obs.rowPtr[0]
  let colIdx = unsafeAddr obs.colIdx[0]
  let obsVals = unsafeAddr obs.obsVals[0]
  var sigma = 0.0
  for _ in 0 ..< 14:
    svt_simd_csr_matvec_f64(rowPtr, colIdx, obsVals, addr x[0], addr y[0], m)
    sigma = cSqrt(svt_simd_norm2_sq_f64(addr y[0], m))
    if sigma < 1e-15:
      return 0.0
    svt_simd_scale_f64(addr y[0], 1.0 / sigma, m)
    svt_simd_csr_matvec_t_f64(rowPtr, colIdx, obsVals, addr y[0], addr x[0], m, n)
    let nx = cSqrt(svt_simd_norm2_sq_f64(addr x[0], n))
    if nx < 1e-15:
      return 0.0
    svt_simd_scale_f64(addr x[0], 1.0 / nx, n)
  sigma

proc solveSvt*(
    obs: var SparseObs,
    tauFactor: float64,
    maxIters: int32,
    tol: float64,
    sMaxCap: int32
): SvtResult =
  let m = obs.m
  let n = obs.n
  let mm = int(m)
  let nn = int(n)
  let mn = float64(m) * float64(n)
  let pRatio = float64(obs.nnz) / mn
  let delta = 1.2 / pRatio
  let tau = tauFactor * cSqrt(mn)

  let topSig = denseTopSigma(obs)
  var k0 = int32(tau / (delta * (if topSig > 1e-12: topSig else: 1.0))) + 1'i32
  if k0 < 1:
    k0 = 1

  # Y_0 = k0 * delta * P_Omega(M)
  for k in 0 ..< int(obs.nnz):
    obs.yVals[k] = float64(k0) * delta * obs.obsVals[k]

  var prevRank = 1'i32
  let lInc = 2'i32
  var uK, sK, vK: seq[float64]

  for iter in 1 .. maxIters:
    var sReq = prevRank + lInc
    if sReq < 4:
      sReq = 4
    if sReq > sMaxCap:
      sReq = sMaxCap

    var krylov = sReq * 2 + 4
    if krylov < 12:
      krylov = 12
    let minDim = if m < n: m else: n
    if krylov > minDim:
      krylov = minDim

    while true:
      lanczosTopKSvd(obs, sReq, krylov, uK, sK, vK)
      if sK.len == 0 or sK[^1] <= tau or sReq >= sMaxCap or sReq >= minDim:
        break
      sReq = min(sReq + 4'i32, min(sMaxCap, minDim))
      krylov = min(minDim, max(krylov, sReq * 2 + 4))

    var rank = 0'i32
    for idx in 0 ..< sK.len:
      if sK[idx] > tau:
        inc rank
      else:
        break
    prevRank = rank

    # Evaluate X^(k) = sum_{t=0}^{rank-1} (s_t - tau) u_t v_t^T on Omega,
    # update Y^(k) = Y^(k-1) + delta * P_Omega(M - X^(k)), and track residual
    var errSq = 0.0
    for i in 0 ..< mm:
      let rowStart = obs.rowPtr[i]
      let rowEnd = obs.rowPtr[i + 1]
      for idx in rowStart ..< rowEnd:
        let j = int(obs.colIdx[idx])
        var xij = 0.0
        for t in 0 ..< int(rank):
          let st = sK[t] - tau
          xij += st * uK[t * mm + i] * vK[t * nn + j]
        let diff = obs.obsVals[idx] - xij
        errSq += diff * diff
        obs.yVals[idx] += delta * diff

    let relErr = cSqrt(errSq) / (if obs.obsFrobNorm > 1e-12: obs.obsFrobNorm else: 1.0)
    result.iters = iter
    result.relObsErr = relErr
    result.finalRank = rank

    if relErr < tol or iter == maxIters:
      result.uFact = uK
      result.vFact = vK
      result.sFact.setLen(int(rank))
      var nuc = 0.0
      for t in 0 ..< int(rank):
        let st = sK[t] - tau
        result.sFact[t] = st
        nuc += st
      result.nuclearNorm = nuc
      result.sigma0 = if rank > 0: result.sFact[0] else: 0.0
      result.sigmaLast = if rank > 0: result.sFact[rank - 1] else: 0.0
      break

  # Compute RMSE on held-out unseen entries
  var testSq = 0.0
  for e in obs.testEntries:
    var pred = 0.0
    for t in 0 ..< int(result.finalRank):
      pred += result.sFact[t] * result.uFact[t * mm + int(e.row)] * result.vFact[t * nn + int(e.col)]
    let d = pred - e.trueVal
    testSq += d * d
  if obs.testEntries.len > 0:
    result.testRmse = cSqrt(testSq / float64(obs.testEntries.len))
  else:
    result.testRmse = 0.0
