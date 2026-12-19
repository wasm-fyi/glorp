{.push checks: off.}

import math_det

const
  GridN* = 32
  TotalN* = GridN * GridN

type
  StencilGrid* = object
    kx*: array[TotalN, float64]
    ky*: array[TotalN, float64]
    diag*: array[TotalN, float64]
    invDiag*: array[TotalN, float64]
    lambdaMin*: float64
    lambdaMax*: float64

  ChebWorkspace* = object
    grid*: StencilGrid
    b*: array[TotalN, float64]
    x*: array[TotalN, float64]
    xTrue*: array[TotalN, float64]
    r*: array[TotalN, float64]
    d*: array[TotalN, float64]
    z*: array[TotalN, float64]
    p*: array[TotalN, float64]
    ap*: array[TotalN, float64]
    tmp*: array[TotalN, float64]

proc initAnisotropicGrid*(g: var StencilGrid, anisoRatio, reaction: float64) =
  let h = 1.0 / float64(GridN + 1)
  let invH2 = 1.0 / (h * h)
  for j in 0 ..< GridN:
    let yc = float64(j + 1) * h
    for i in 0 ..< GridN:
      let xc = float64(i + 1) * h
      let idx = j * GridN + i
      # Smooth spatially varying conductivity tensor
      let kxVal = (1.0 + 0.6 * xc * (1.0 - xc) + 0.25 * yc) * invH2
      let kyVal = anisoRatio * (1.0 + 0.5 * yc * (1.0 - yc) + 0.2 * xc) * invH2
      g.kx[idx] = kxVal
      g.ky[idx] = kyVal

  for j in 0 ..< GridN:
    for i in 0 ..< GridN:
      let idx = j * GridN + i
      let kxC = g.kx[idx]
      let kyC = g.ky[idx]
      var d = reaction + 2.0 * (kxC + kyC)
      if i > 0: d += 0.5 * (g.kx[idx - 1] - kxC)
      if i + 1 < GridN: d += 0.5 * (g.kx[idx + 1] - kxC)
      if j > 0: d += 0.5 * (g.ky[idx - GridN] - kyC)
      if j + 1 < GridN: d += 0.5 * (g.ky[idx + GridN] - kyC)
      g.diag[idx] = d
      g.invDiag[idx] = 1.0 / d

proc applyMatrixFree*(g: StencilGrid, x: openArray[float64], y: var openArray[float64]) =
  for j in 0 ..< GridN:
    let rowBase = j * GridN
    for i in 0 ..< GridN:
      let idx = rowBase + i
      var sum = g.diag[idx] * x[idx]
      if i > 0:
        let cW = -0.5 * (g.kx[idx] + g.kx[idx - 1])
        sum += cW * x[idx - 1]
      if i + 1 < GridN:
        let cE = -0.5 * (g.kx[idx] + g.kx[idx + 1])
        sum += cE * x[idx + 1]
      if j > 0:
        let cS = -0.5 * (g.ky[idx] + g.ky[idx - GridN])
        sum += cS * x[idx - GridN]
      if j + 1 < GridN:
        let cN = -0.5 * (g.ky[idx] + g.ky[idx + GridN])
        sum += cN * x[idx + GridN]
      y[idx] = sum

# Estimate Gershgorin spectral bounds for the Jacobi-preconditioned operator D^-1 A
proc estimateGershgorinBounds*(g: var StencilGrid) =
  var lMin = 1e30
  var lMax = 0.0
  for j in 0 ..< GridN:
    let rowBase = j * GridN
    for i in 0 ..< GridN:
      let idx = rowBase + i
      var offSum = 0.0
      if i > 0: offSum += absDet(0.5 * (g.kx[idx] + g.kx[idx - 1]))
      if i + 1 < GridN: offSum += absDet(0.5 * (g.kx[idx] + g.kx[idx + 1]))
      if j > 0: offSum += absDet(0.5 * (g.ky[idx] + g.ky[idx - GridN]))
      if j + 1 < GridN: offSum += absDet(0.5 * (g.ky[idx] + g.ky[idx + GridN]))
      let radius = offSum * g.invDiag[idx]
      let lo = 1.0 - radius
      let hi = 1.0 + radius
      if lo < lMin: lMin = lo
      if hi > lMax: lMax = hi
  if lMin < 1e-4: lMin = 1e-4
  g.lambdaMin = lMin
  g.lambdaMax = lMax

# Matrix-free 3-term Chebyshev polynomial smoother (zero inner products!)
proc chebyshevSmooth*(
  g: StencilGrid,
  bVec: openArray[float64],
  xVec: var openArray[float64],
  rVec: var openArray[float64],
  dVec: var openArray[float64],
  eigLow, eigHigh: float64,
  degree: int
) =
  if degree <= 0: return
  let theta = 0.5 * (eigHigh + eigLow)
  let delta = 0.5 * (eigHigh - eigLow)
  let sigma = theta / delta
  var rhoPrev = 1.0 / sigma

  # k = 0
  applyMatrixFree(g, xVec, rVec)
  for i in 0 ..< TotalN:
    let z0 = (bVec[i] - rVec[i]) * g.invDiag[i]
    let d0 = z0 / theta
    dVec[i] = d0
    xVec[i] += d0

  # k = 1 .. degree - 1
  for k in 1 ..< degree:
    let rhoCurr = 1.0 / (2.0 * sigma - rhoPrev)
    let c1 = rhoCurr * rhoPrev
    let c2 = (2.0 * rhoCurr) / delta
    applyMatrixFree(g, xVec, rVec)
    for i in 0 ..< TotalN:
      let zk = (bVec[i] - rVec[i]) * g.invDiag[i]
      let dk = c1 * dVec[i] + c2 * zk
      dVec[i] = dk
      xVec[i] += dk
    rhoPrev = rhoCurr

proc vecDot(a, b: openArray[float64]): float64 =
  var s = 0.0
  for i in 0 ..< TotalN: s += a[i] * b[i]
  s

proc vecNorm2(a: openArray[float64]): float64 =
  sqrtDet(vecDot(a, a))

# Chebyshev-preconditioned Conjugate Gradient (using degree-m Chebyshev polynomial as M^-1)
proc chebyshevPcg*(ws: var ChebWorkspace, polyDeg, maxOuter: int, tol: float64): tuple[iters: int, relRes: float64] =
  for i in 0 ..< TotalN:
    ws.x[i] = 0.0
    ws.r[i] = ws.b[i]

  let bNorm = vecNorm2(ws.b)
  let bSafe = if bNorm > 1e-30: bNorm else: 1.0

  # Apply Chebyshev polynomial preconditioner z = P(D^-1 A) r starting from zero initial guess
  for i in 0 ..< TotalN: ws.z[i] = 0.0
  chebyshevSmooth(ws.grid, ws.r, ws.z, ws.tmp, ws.d, 0.08 * ws.grid.lambdaMax, 1.02 * ws.grid.lambdaMax, polyDeg)
  for i in 0 ..< TotalN: ws.p[i] = ws.z[i]

  var rzOld = vecDot(ws.r, ws.z)
  var iters = 0
  for iter in 1 .. maxOuter:
    applyMatrixFree(ws.grid, ws.p, ws.ap)
    let pAp = vecDot(ws.p, ws.ap)
    if pAp <= 1e-35: break
    let alpha = rzOld / pAp
    for i in 0 ..< TotalN:
      ws.x[i] += alpha * ws.p[i]
      ws.r[i] -= alpha * ws.ap[i]
    iters = iter
    let rel = vecNorm2(ws.r) / bSafe
    if rel <= tol:
      return (iters, rel)

    for i in 0 ..< TotalN: ws.z[i] = 0.0
    chebyshevSmooth(ws.grid, ws.r, ws.z, ws.tmp, ws.d, 0.08 * ws.grid.lambdaMax, 1.02 * ws.grid.lambdaMax, polyDeg)
    let rzNew = vecDot(ws.r, ws.z)
    let beta = rzNew / rzOld
    for i in 0 ..< TotalN:
      ws.p[i] = ws.z[i] + beta * ws.p[i]
    rzOld = rzNew

  (iters, vecNorm2(ws.r) / bSafe)
