import std/math, complex_la, poly_system

type
  PathStats* = object
    converged*: bool
    steps*: int
    rejects*: int
    residual*: float64
    root*: seq[Complex64]

  SystemSolveReport* = object
    totalPaths*: int
    convergedPaths*: int
    distinctRoots*: int
    totalSteps*: int
    totalRejects*: int
    maxResidual*: float64
    roots*: seq[seq[Complex64]]

proc evalHomotopy(
  startSys, targetSys: PolySystem,
  gamma: Complex64,
  z: openArray[Complex64],
  t: float64,
  hOut: var seq[Complex64],
  jOut: var seq[Complex64],
  dhDtOut: var seq[Complex64]
) =
  ## H(z, t) = gamma * (1 - t) * G(z) + t * F(z)
  let n = targetSys.nVars
  var gVal, fVal, gJac, fJac: seq[Complex64]
  evalSystemAndJac(startSys, z, gVal, gJac)
  evalSystemAndJac(targetSys, z, fVal, fJac)

  let cG = (1.0 - t) * gamma
  let cF = c64(t, 0.0)
  hOut.setLen(n)
  jOut.setLen(n * n)
  dhDtOut.setLen(n)
  for i in 0 ..< n:
    hOut[i] = cG * gVal[i] + cF * fVal[i]
    dhDtOut[i] = fVal[i] - gamma * gVal[i]
  for k in 0 ..< n * n:
    jOut[k] = cG * gJac[k] + cF * fJac[k]

proc computeTangent(
  startSys, targetSys: PolySystem,
  gamma: Complex64,
  z: openArray[Complex64],
  t: float64,
  dzDt: var seq[Complex64]
): bool =
  let n = targetSys.nVars
  var hVal, jMat, dhDt: seq[Complex64]
  evalHomotopy(startSys, targetSys, gamma, z, t, hVal, jMat, dhDt)
  var rhs = newSeq[Complex64](n)
  for i in 0 ..< n:
    rhs[i] = -dhDt[i]
  solveComplexLinear(jMat, rhs, n, dzDt)

proc newtonCorrect(
  startSys, targetSys: PolySystem,
  gamma: Complex64,
  t: float64,
  z: var seq[Complex64],
  maxIter: int,
  tol: float64
): bool =
  let n = targetSys.nVars
  var hVal, jMat, dhDt, delta: seq[Complex64]
  for _ in 0 ..< maxIter:
    evalHomotopy(startSys, targetSys, gamma, z, t, hVal, jMat, dhDt)
    if normInfVec(hVal) < tol:
      return true
    var rhs = newSeq[Complex64](n)
    for i in 0 ..< n:
      rhs[i] = -hVal[i]
    if not solveComplexLinear(jMat, rhs, n, delta):
      return false
    for i in 0 ..< n:
      z[i] = z[i] + delta[i]
    if norm2Vec(delta) < tol:
      evalHomotopy(startSys, targetSys, gamma, z, t, hVal, jMat, dhDt)
      if normInfVec(hVal) < tol * 10.0:
        return true
  evalHomotopy(startSys, targetSys, gamma, z, t, hVal, jMat, dhDt)
  normInfVec(hVal) < tol * 10.0

proc polishTargetRoot(targetSys: PolySystem, z: var seq[Complex64]): float64 =
  let n = targetSys.nVars
  var fVal, jMat, delta: seq[Complex64]
  for _ in 0 ..< 8:
    evalSystemAndJac(targetSys, z, fVal, jMat)
    let r = normInfVec(fVal)
    if r < 1.0e-13:
      return r
    var rhs = newSeq[Complex64](n)
    for i in 0 ..< n:
      rhs[i] = -fVal[i]
    if not solveComplexLinear(jMat, rhs, n, delta):
      return r
    for i in 0 ..< n:
      z[i] = z[i] + delta[i]
  evalSystem(targetSys, z, fVal)
  normInfVec(fVal)

proc trackPath*(
  startSys, targetSys: PolySystem,
  gamma: Complex64,
  zStart: openArray[Complex64]
): PathStats =
  let n = targetSys.nVars
  var z = @zStart
  var t = 0.0
  var dt = 0.05
  let minDt = 1.0e-6
  let maxDt = 0.2
  var steps = 0
  var rejects = 0
  var k1, k2, zMid, zTrial: seq[Complex64]

  while t < 1.0 - 1.0e-12 and steps < 2500:
    if t + dt > 1.0:
      dt = 1.0 - t

    # Heun / RK2 predictor along Davidenko tangent dz/dt = -J_z^{-1} dH/dt
    if not computeTangent(startSys, targetSys, gamma, z, t, k1):
      dt *= 0.5
      inc rejects
      if dt < minDt:
        return PathStats(converged: false, steps: steps, rejects: rejects, residual: 1.0e9, root: z)
      continue

    zMid.setLen(n)
    for i in 0 ..< n:
      zMid[i] = z[i] + (0.5 * dt) * k1[i]

    var okPred = computeTangent(startSys, targetSys, gamma, zMid, t + 0.5 * dt, k2)
    zTrial.setLen(n)
    if okPred:
      for i in 0 ..< n:
        zTrial[i] = z[i] + dt * k2[i]
    else:
      for i in 0 ..< n:
        zTrial[i] = z[i] + dt * k1[i]

    # Guard against divergence to infinity
    if norm2Vec(zTrial) > 1.0e4:
      dt *= 0.5
      inc rejects
      if dt < minDt:
        return PathStats(converged: false, steps: steps, rejects: rejects, residual: 1.0e9, root: z)
      continue

    let tNext = t + dt
    let tolCorr = if tNext > 0.98: 1.0e-10 else: 1.0e-8
    if newtonCorrect(startSys, targetSys, gamma, tNext, zTrial, 5, tolCorr):
      # Check step distance to keep from jumping across paths
      var stepDiff = 0.0
      for i in 0 ..< n:
        stepDiff += abs2(zTrial[i] - z[i])
      stepDiff = sqrt(stepDiff)
      if stepDiff > 0.85 and dt > minDt * 4.0:
        dt *= 0.5
        inc rejects
        continue

      z = zTrial
      t = tNext
      inc steps
      if stepDiff < 0.15 and dt < maxDt:
        dt = min(maxDt, dt * 1.45)
    else:
      dt *= 0.5
      inc rejects
      if dt < minDt:
        return PathStats(converged: false, steps: steps, rejects: rejects, residual: 1.0e9, root: z)

  if t < 1.0 - 1.0e-8:
    return PathStats(converged: false, steps: steps, rejects: rejects, residual: 1.0e9, root: z)

  let res = polishTargetRoot(targetSys, z)
  let ok = res < 1.0e-9 and norm2Vec(z) < 1.0e3
  PathStats(converged: ok, steps: steps, rejects: rejects, residual: res, root: z)

proc rootLess(a, b: seq[Complex64]): bool =
  for i in 0 ..< a.len:
    if abs(a[i].re - b[i].re) > 1.0e-5:
      return a[i].re < b[i].re
    if abs(a[i].im - b[i].im) > 1.0e-5:
      return a[i].im < b[i].im
  false

proc solvePolynomialSystem*(
  targetSys: PolySystem,
  gamma: Complex64,
  seedOffsets: openArray[Complex64]
): SystemSolveReport =
  let (startSys, startRoots) = buildTotalDegreeStart(targetSys, seedOffsets)
  var rep = SystemSolveReport(
    totalPaths: startRoots.len,
    convergedPaths: 0,
    distinctRoots: 0,
    totalSteps: 0,
    totalRejects: 0,
    maxResidual: 0.0,
    roots: @[]
  )

  for pIdx in 0 ..< startRoots.len:
    let st = trackPath(startSys, targetSys, gamma, startRoots[pIdx])
    rep.totalSteps += st.steps
    rep.totalRejects += st.rejects
    if st.converged:
      inc rep.convergedPaths
      if st.residual > rep.maxResidual:
        rep.maxResidual = st.residual

      var foundDup = false
      for rIdx in 0 ..< rep.roots.len:
        var dist = 0.0
        for v in 0 ..< targetSys.nVars:
          dist += abs2(rep.roots[rIdx][v] - st.root[v])
        if sqrt(dist) < 1.0e-4:
          foundDup = true
          break
      if not foundDup:
        rep.roots.add(st.root)

  # Deterministic insertion sort on distinct roots for order-independent checksum
  for i in 1 ..< rep.roots.len:
    let key = rep.roots[i]
    var j = i - 1
    while j >= 0 and rootLess(key, rep.roots[j]):
      rep.roots[j + 1] = rep.roots[j]
      dec j
    rep.roots[j + 1] = key
  rep.distinctRoots = rep.roots.len
  rep
