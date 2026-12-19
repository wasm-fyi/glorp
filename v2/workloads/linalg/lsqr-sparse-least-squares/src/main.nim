import std/math
import sparse_pair, lsqr

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var x = h
  var w = v
  for _ in 0 ..< 8:
    x = (x xor (w and 0xFF'u64)) * 1099511628211'u64
    w = w shr 8
  x

proc quantizeF64(x, scale: float64): uint64 {.inline.} =
  let s = x * scale
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc verifyNormalResidual(
  sp: SparsePair,
  b: openArray[float64],
  x: openArray[float64],
  damp: float64
): tuple[resNorm: float64, gradNorm: float64] =
  var r = newSeq[float64](sp.m)
  aprod1(sp, x, r)
  var r2 = 0.0
  for i in 0 ..< sp.m:
    let d = r[i] - b[i]
    r[i] = d
    r2 += d * d

  # grad = A^T * (A*x - b) + damp^2 * x
  var grad = newSeq[float64](sp.n)
  aprod2(sp, r, grad)
  let d2 = damp * damp
  var g2 = 0.0
  for j in 0 ..< sp.n:
    grad[j] += d2 * x[j]
    g2 += grad[j] * grad[j]
  (sqrt(r2), sqrt(g2))

proc runTomographyCase(
  gridN, numAngles, raysPerAngle: int,
  noiseAmp, damp, atol, btol, maxGradTol: float64,
  itnlim: int,
  h: var uint64,
  tag: uint64
): uint64 =
  let (sp, b, xTrue) = buildTomographySystem(gridN, numAngles, raysPerAngle, noiseAmp)
  discard xTrue
  let res = solveLsqr(sp, b, damp, atol, btol, 1.0e10, itnlim)
  let (resNorm, gradNorm) = verifyNormalResidual(sp, b, res.x, damp)

  if gradNorm > maxGradTol:
    return 0xDEAD0000'u64 or tag

  h = fnv1a64(h, uint64(sp.m))
  h = fnv1a64(h, uint64(sp.n))
  h = fnv1a64(h, uint64(sp.nnz))
  h = fnv1a64(h, uint64(res.iters))
  h = fnv1a64(h, quantizeF64(resNorm, 1.0e8))
  h = fnv1a64(h, quantizeF64(gradNorm, 1.0e8))
  for j in 0 ..< sp.n:
    h = fnv1a64(h, quantizeF64(res.x[j], 1.0e6))
  0'u64

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # 1. Known-answer test: 6x6 consistent tomography (n=36, ~140 rays), damp=0
  var err = runTomographyCase(6, 12, 12, 0.0, 0.0, 1.0e-13, 1.0e-13, 1.0e-7, 400, h, 1'u64)
  if err != 0'u64: return err

  # 2. Medium Case A: 16x16 consistent overdetermined tomography (n=256, ~720 rays), damp=0
  err = runTomographyCase(16, 24, 30, 0.0, 0.0, 1.0e-11, 1.0e-11, 1.0e-5, 1200, h, 2'u64)
  if err != 0'u64: return err

  # 3. Medium Case B: 18x18 noisy ill-conditioned tomography (n=324, ~840 rays), Tikhonov damp=0.12
  err = runTomographyCase(18, 28, 30, 0.04, 0.12, 1.0e-11, 1.0e-11, 1.0e-5, 1200, h, 3'u64)
  if err != 0'u64: return err

  h
