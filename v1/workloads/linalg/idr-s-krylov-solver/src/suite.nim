{.push checks: off.}

import std/math
import csr
import idrs

proc fnv1a64*(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc quantizeF64(v, scale: float64): uint64 =
  let x = v * scale
  let q = int64(if x >= 0.0: x + 0.5 else: x - 0.5)
  uint64(q)

proc hashVec(h: uint64; v: openArray[float64]; scale: float64; stride: int): uint64 =
  var acc = h
  var i = 0
  while i < len(v):
    acc = fnv1a64(acc, quantizeF64(v[i], scale))
    i += stride
  acc

# KAT 1: 8x8 nonsymmetric banded matrix with planted exact solution
proc verifyKatSmall(h: var uint64): bool =
  let n = 8
  var A: CsrMatrix
  A.n = n
  A.rowPtr = newSeq[int32](n + 1)
  for i in 0 ..< n:
    A.rowPtr[i] = int32(len(A.colIdx))
    if i > 0:
      A.colIdx.add(int32(i - 1))
      A.vals.add(-1.4)
    A.colIdx.add(int32(i))
    A.vals.add(4.5 + 0.25 * float64(i))
    if i + 1 < n:
      A.colIdx.add(int32(i + 1))
      A.vals.add(0.65)
    if i + 2 < n:
      A.colIdx.add(int32(i + 2))
      A.vals.add(-0.2)
  A.rowPtr[n] = int32(len(A.colIdx))

  var xTrue = newSeq[float64](n)
  for i in 0 ..< n:
    xTrue[i] = float64((i mod 4) + 1) * (if (i and 1) == 0: 1.0 else: -0.5)
  var b = newSeq[float64](n)
  matVec(A, xTrue, b)

  let pre = buildIlu0Precond(A)
  var x: seq[float64]
  let res = solveIdrS(A, pre, b, x, s = 4, tol = 1e-12, maxIters = 100)
  if not res.converged:
    return false
  for i in 0 ..< n:
    if abs(x[i] - xTrue[i]) > 1e-10:
      return false
  h = hashVec(h, x, 1e9, 1)
  true

# Build 2D upwind convection-diffusion-reaction matrix on nx x ny grid
proc buildConvDiff2D(nx, ny: int; peclet, reaction: float64): CsrMatrix =
  let n = nx * ny
  result.n = n
  result.rowPtr = newSeq[int32](n + 1)
  let h = 1.0 / float64(nx + 1)
  let diff = 1.0 / (h * h)
  let wx = peclet / h
  let wy = 0.6 * peclet / h

  for iy in 0 ..< ny:
    for ix in 0 ..< nx:
      let row = iy * nx + ix
      result.rowPtr[row] = int32(len(result.colIdx))
      if iy > 0:
        result.colIdx.add(int32(row - nx))
        result.vals.add(-diff - wy)
      if ix > 0:
        result.colIdx.add(int32(row - 1))
        result.vals.add(-diff - wx)
      result.colIdx.add(int32(row))
      result.vals.add(4.0 * diff + wx + wy + reaction)
      if ix + 1 < nx:
        result.colIdx.add(int32(row + 1))
        result.vals.add(-diff)
      if iy + 1 < ny:
        result.colIdx.add(int32(row + nx))
        result.vals.add(-diff)
  result.rowPtr[n] = int32(len(result.colIdx))

# Build 3D convection-diffusion matrix on nx x ny x nz grid
proc buildConvDiff3D(nx, ny, nz: int; peclet: float64): CsrMatrix =
  let n = nx * ny * nz
  result.n = n
  result.rowPtr = newSeq[int32](n + 1)
  let strideZ = nx * ny
  let d = 1.0
  let ax = 0.35 * peclet
  let ay = 0.25 * peclet
  let az = 0.15 * peclet

  for iz in 0 ..< nz:
    for iy in 0 ..< ny:
      for ix in 0 ..< nx:
        let row = iz * strideZ + iy * nx + ix
        result.rowPtr[row] = int32(len(result.colIdx))
        if iz > 0:
          result.colIdx.add(int32(row - strideZ))
          result.vals.add(-d - az)
        if iy > 0:
          result.colIdx.add(int32(row - nx))
          result.vals.add(-d - ay)
        if ix > 0:
          result.colIdx.add(int32(row - 1))
          result.vals.add(-d - ax)
        result.colIdx.add(int32(row))
        result.vals.add(6.0 * d + ax + ay + az + 0.5)
        if ix + 1 < nx:
          result.colIdx.add(int32(row + 1))
          result.vals.add(-d)
        if iy + 1 < ny:
          result.colIdx.add(int32(row + nx))
          result.vals.add(-d)
        if iz + 1 < nz:
          result.colIdx.add(int32(row + strideZ))
          result.vals.add(-d)
  result.rowPtr[n] = int32(len(result.colIdx))

proc runIdrsSuite*(h: var uint64): bool =
  if not verifyKatSmall(h):
    return false

  # 2D 24x24 (N=576) nonsymmetric convection-diffusion-reaction with ILU(0) + IDR(4)
  let A2 = buildConvDiff2D(24, 24, 0.35, 12.0)
  var b2 = newSeq[float64](A2.n)
  for i in 0 ..< A2.n:
    b2[i] = sin(0.17 * float64(i + 1)) + 0.3 * cos(0.07 * float64(i))
  let pre2 = buildIlu0Precond(A2)
  var x2: seq[float64]
  let r2 = solveIdrS(A2, pre2, b2, x2, s = 4, tol = 1e-10, maxIters = 500)
  if not r2.converged or r2.relRes > 1e-9:
    return false
  h = fnv1a64(h, uint64(r2.iters))
  h = hashVec(h, x2, 1e7, 4)

  # 3D 8x8x9 (N=576) convection-diffusion with ILU(0) + IDR(4)
  let A3 = buildConvDiff3D(8, 8, 9, 4.5)
  var b3 = newSeq[float64](A3.n)
  for i in 0 ..< A3.n:
    b3[i] = cos(0.13 * float64(i + 1)) + 0.25 * float64((i mod 5) - 2)
  let pre3 = buildIlu0Precond(A3)
  var x3: seq[float64]
  let r3 = solveIdrS(A3, pre3, b3, x3, s = 4, tol = 1e-10, maxIters = 500)
  if not r3.converged or r3.relRes > 1e-9:
    return false
  h = fnv1a64(h, uint64(r3.iters))
  h = hashVec(h, x3, 1e7, 4)

  # Nonsymmetric multi-band system N=400 with Jacobi preconditioning + IDR(4)
  let n4 = 400
  var A4: CsrMatrix
  A4.n = n4
  A4.rowPtr = newSeq[int32](n4 + 1)
  for i in 0 ..< n4:
    A4.rowPtr[i] = int32(len(A4.colIdx))
    if i >= 5:
      A4.colIdx.add(int32(i - 5))
      A4.vals.add(-0.45)
    if i >= 1:
      A4.colIdx.add(int32(i - 1))
      A4.vals.add(-1.25)
    A4.colIdx.add(int32(i))
    A4.vals.add(4.2 + 0.01 * float64(i mod 13))
    if i + 1 < n4:
      A4.colIdx.add(int32(i + 1))
      A4.vals.add(0.85)
    if i + 5 < n4:
      A4.colIdx.add(int32(i + 5))
      A4.vals.add(0.25)
  A4.rowPtr[n4] = int32(len(A4.colIdx))

  var b4 = newSeq[float64](n4)
  for i in 0 ..< n4:
    b4[i] = 1.0 + 0.5 * sin(0.29 * float64(i))
  let pre4 = buildJacobiPrecond(A4)
  var x4: seq[float64]
  let r4 = solveIdrS(A4, pre4, b4, x4, s = 4, tol = 1e-10, maxIters = 500)
  if not r4.converged or r4.relRes > 1e-9:
    return false
  h = fnv1a64(h, uint64(r4.iters))
  h = hashVec(h, x4, 1e7, 4)

  true
