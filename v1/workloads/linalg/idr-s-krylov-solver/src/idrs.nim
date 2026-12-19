{.push checks: off.}

import std/math
import csr

type
  IdrsResult* = object
    iters*: int
    relRes*: float64
    converged*: bool

proc solveSmallSystem(s: int; M: openArray[float64]; rhs: openArray[float64]; x: var openArray[float64]): bool =
  var A = newSeq[float64](s * s)
  var b = newSeq[float64](s)
  for i in 0 ..< s * s:
    A[i] = M[i]
  for i in 0 ..< s:
    b[i] = rhs[i]

  for k in 0 ..< s:
    var piv = k
    var maxV = abs(A[k * s + k])
    for i in (k + 1) ..< s:
      let v = abs(A[i * s + k])
      if v > maxV:
        maxV = v
        piv = i
    if maxV < 1e-30:
      return false
    if piv != k:
      for j in k ..< s:
        swap(A[k * s + j], A[piv * s + j])
      swap(b[k], b[piv])
    let diag = A[k * s + k]
    for i in (k + 1) ..< s:
      let f = A[i * s + k] / diag
      A[i * s + k] = 0.0
      for j in (k + 1) ..< s:
        A[i * s + j] -= f * A[k * s + j]
      b[i] -= f * b[k]

  for k in countdown(s - 1, 0):
    var sum = b[k]
    for j in (k + 1) ..< s:
      sum -= A[k * s + j] * x[j]
    x[k] = sum / A[k * s + k]
  true

# Sonneveld & van Gijzen (2008) IDR(s) with right preconditioning and omega angle stabilization.
proc solveIdrS*(
  A: CsrMatrix;
  precond: Ilu0Precond;
  b: openArray[float64];
  x: var seq[float64];
  s: int = 4;
  tol: float64 = 1e-10;
  maxIters: int = 600
): IdrsResult =
  let n = A.n
  x = newSeq[float64](n)
  result.iters = 0
  result.relRes = 1.0
  result.converged = false

  let normB = norm2Vec(b)
  if normB == 0.0:
    result.relRes = 0.0
    result.converged = true
    return

  var r = newSeq[float64](n)
  for i in 0 ..< n:
    r[i] = b[i]
  var normR = normB

  # Orthonormal shadow space P[0..s-1]
  var P = newSeq[seq[float64]](s)
  var state = 0x5A17C0DE12345679'u64
  for k in 0 ..< s:
    P[k] = newSeq[float64](n)
    for i in 0 ..< n:
      state += 0x9e3779b97f4a7c15'u64
      var z = (state xor (state shr 30)) * 0xbf58476d1ce4e5b9'u64
      z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
      z = z xor (z shr 31)
      let u = float64(z and 0xFFFFFFFF'u64) / 4294967296.0 - 0.5
      P[k][i] = if k == 0: r[i] / normR + 0.1 * u else: u
    for j in 0 ..< k:
      let proj = dotVec(P[j], P[k])
      for i in 0 ..< n:
        P[k][i] -= proj * P[j][i]
    let nrm = norm2Vec(P[k])
    if nrm > 1e-24:
      let inv = 1.0 / nrm
      for i in 0 ..< n:
        P[k][i] *= inv

  var G = newSeq[seq[float64]](s)
  var U = newSeq[seq[float64]](s)
  for k in 0 ..< s:
    G[k] = newSeq[float64](n)
    U[k] = newSeq[float64](n)

  var M = newSeq[float64](s * s)
  for k in 0 ..< s:
    M[k * s + k] = 1.0

  var f = newSeq[float64](s)
  for k in 0 ..< s:
    f[k] = dotVec(P[k], r)

  var v = newSeq[float64](n)
  var vp = newSeq[float64](n)
  var t = newSeq[float64](n)
  var c = newSeq[float64](s)

  var omega = 1.0
  let kappa = 0.7
  var iterCount = 0

  while normR / normB > tol and iterCount < maxIters:
    # Solve M * c = f (M is lower-triangular-updated s x s)
    if not solveSmallSystem(s, M, f, c):
      break

    for k in 0 ..< s:
      # v = r - sum_{j=k}^{s-1} c[j] * G[j]
      for i in 0 ..< n:
        var vi = r[i]
        for j in k ..< s:
          vi -= c[j] * G[j][i]
        v[i] = vi

      applyPrecond(precond, A, v, vp)

      # U[k] = omega * vp + sum_{j=k}^{s-1} c[j] * U[j]
      for i in 0 ..< n:
        var ui = omega * vp[i]
        for j in k ..< s:
          ui += c[j] * U[j][i]
        U[k][i] = ui

      # G[k] = A * U[k]
      matVec(A, U[k], G[k])

      # Bi-orthogonalize G[k] against P[0..k-1]
      for i in 0 ..< k:
        let mii = M[i * s + i]
        if abs(mii) > 1e-30:
          let alpha = dotVec(P[i], G[k]) / mii
          for m in 0 ..< n:
            G[k][m] -= alpha * G[i][m]
            U[k][m] -= alpha * U[i][m]

      # Update column k of M (rows k..s-1)
      for j in k ..< s:
        M[j * s + k] = dotVec(P[j], G[k])

      let mkk = M[k * s + k]
      if abs(mkk) < 1e-30:
        iterCount = maxIters
        break

      let beta = f[k] / mkk
      for i in 0 ..< n:
        x[i] += beta * U[k][i]
        r[i] -= beta * G[k][i]

      normR = norm2Vec(r)
      iterCount += 1
      if normR / normB <= tol or iterCount >= maxIters:
        break

      for j in (k + 1) ..< s:
        f[j] -= beta * M[j * s + k]

    if normR / normB <= tol or iterCount >= maxIters:
      break

    # Entering subspace G_{j+1}: omega step with Sleijpen-van der Vorst stabilization
    applyPrecond(precond, A, r, vp)
    matVec(A, vp, t)
    let nt = norm2Vec(t)
    let nr = normR
    if nt < 1e-30 or nr < 1e-30:
      break
    let tr = dotVec(t, r)
    let rho = tr / (nt * nr)
    omega = tr / (nt * nt)
    if abs(rho) < kappa:
      let sgn = if rho >= 0.0: 1.0 else: -1.0
      omega = (sgn * kappa * nr) / nt

    for i in 0 ..< n:
      x[i] += omega * vp[i]
      r[i] -= omega * t[i]
    normR = norm2Vec(r)
    iterCount += 1

    for k in 0 ..< s:
      f[k] = dotVec(P[k], r)

  # Recompute true residual ||b - A*x||_2 / ||b||_2
  matVec(A, x, t)
  var trueRes2 = 0.0
  for i in 0 ..< n:
    let d = b[i] - t[i]
    trueRes2 += d * d
  result.iters = iterCount
  result.relRes = sqrt(trueRes2) / normB
  result.converged = result.relRes <= tol * 10.0
