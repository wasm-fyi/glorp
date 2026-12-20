{.push checks: off.}

import romberg

proc glorp_heap_reset() {.importc.}

const PI = 3.14159265358979323846

proc fnvMixU64(h: uint64, v: uint64): uint64 {.inline.} =
  var x = h
  for s in 0 ..< 8:
    x = x xor ((v shr (s * 8)) and 0xff'u64)
    x = x * 0x100000001b3'u64
  x

proc fnvMixF64(h: uint64, v: float64): uint64 {.inline.} =
  let q = int64(v * 1000000000.0 + (if v >= 0.0: 0.5 else: -0.5))
  fnvMixU64(h, cast[uint64](q))

# Test integrands
proc fCircle(x: float64, p: float64): float64 {.nimcall.} =
  4.0 / (p + x * x)

proc fGaussian(x: float64, p: float64): float64 {.nimcall.} =
  c_exp(-p * x * x)

proc fXSin(x: float64, p: float64): float64 {.nimcall.} =
  x * c_sin(p * x)

proc fPolyLog(x: float64, p: float64): float64 {.nimcall.} =
  x * x * x * c_log(p + x)

proc fRunge(x: float64, p: float64): float64 {.nimcall.} =
  1.0 / (1.0 + p * x * x)

proc fPlanck(x: float64, p: float64): float64 {.nimcall.} =
  let ex = c_exp(p * x)
  (x * x * x) / (ex - 1.0)

proc fCauchy(x: float64, p: float64): float64 {.nimcall.} =
  c_exp(p * c_cos(x)) * c_cos(p * c_sin(x))

proc fDampedOsc(x: float64, p: float64): float64 {.nimcall.} =
  c_cos(p * x) * c_exp(-0.4 * x)

proc mixTableau(digest: var uint64, res: RombergResult) =
  digest = fnvMixF64(digest, res.value)
  digest = fnvMixU64(digest, uint64(res.levelsUsed))
  digest = fnvMixU64(digest, uint64(res.evals))
  for i in 0'i32 .. res.levelsUsed:
    for j in 0'i32 .. i:
      digest = fnvMixF64(digest, res.tableau[triIdx(i, j)])

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # 1. Analytic verification suite
  let r1 = rombergIntegrate(fCircle, 1.0, 0.0, 1.0, 1.0e-12, 4, 12)
  if not r1.converged or c_fabs(r1.value - PI) > 1.0e-11:
    return 0xDEAD0001'u64
  mixTableau(digest, r1)

  let r3 = rombergIntegrate(fXSin, 1.0, 0.0, PI, 1.0e-12, 4, 12)
  if not r3.converged or c_fabs(r3.value - PI) > 1.0e-11:
    return 0xDEAD0002'u64
  mixTableau(digest, r3)

  let r4 = rombergIntegrate(fPolyLog, 1.0, 0.0, 1.0, 1.0e-12, 4, 12)
  if not r4.converged or c_fabs(r4.value - (7.0 / 48.0)) > 1.0e-11:
    return 0xDEAD0003'u64
  mixTableau(digest, r4)

  let r5 = rombergIntegrate(fRunge, 25.0, -1.0, 1.0, 1.0e-11, 5, 14)
  let exactRunge = 0.4 * c_atan(5.0)
  if not r5.converged or c_fabs(r5.value - exactRunge) > 1.0e-10:
    return 0xDEAD0004'u64
  mixTableau(digest, r5)

  let r7 = rombergIntegrate(fCauchy, 1.0, 0.0, 2.0 * PI, 1.0e-11, 4, 12)
  if not r7.converged or c_fabs(r7.value - 2.0 * PI) > 1.0e-10:
    return 0xDEAD0005'u64
  mixTableau(digest, r7)

  # 2. Parametric quadrature sweeps across Gaussian, Planck, and damped oscillators
  for k in 1'i32 .. 12'i32:
    let alpha = 0.25 + 0.15 * float64(k)
    let rg = rombergIntegrate(fGaussian, alpha, 0.0, 2.5, 1.0e-11, 4, 12)
    if not rg.converged:
      return 0xDEAD0010'u64 or uint64(k)
    mixTableau(digest, rg)

    let beta = 0.8 + 0.1 * float64(k)
    let rp = rombergIntegrate(fPlanck, beta, 0.05, 6.0, 1.0e-11, 4, 12)
    if not rp.converged:
      return 0xDEAD0020'u64 or uint64(k)
    mixTableau(digest, rp)

    let omega = 2.0 + 1.25 * float64(k)
    let ro = rombergIntegrate(fDampedOsc, omega, 0.0, 3.0, 1.0e-11, 5, 13)
    let eNeg = c_exp(-1.2)
    let exactOsc = (0.4 * (1.0 - eNeg * c_cos(3.0 * omega)) + omega * eNeg * c_sin(3.0 * omega)) / (0.16 + omega * omega)
    if not ro.converged or c_fabs(ro.value - exactOsc) > 1.0e-9:
      return 0xDEAD0030'u64 or uint64(k)
    mixTableau(digest, ro)

  digest
