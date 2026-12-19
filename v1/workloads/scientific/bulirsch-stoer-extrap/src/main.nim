{.push checks: off.}

import math_det
import bulirsch_stoer

const PI = 3.14159265358979323846

proc keplerRhs(t: float64, y: openArray[float64], dydt: var openArray[float64]) =
  let r2 = y[0] * y[0] + y[1] * y[1]
  let r = sqrtDet(r2)
  let invR3 = 1.0 / (r2 * r)
  dydt[0] = y[2]
  dydt[1] = y[3]
  dydt[2] = -y[0] * invR3
  dydt[3] = -y[1] * invR3

proc henonHeilesRhs(t: float64, y: openArray[float64], dydt: var openArray[float64]) =
  ## H = 0.5*(px^2 + py^2) + 0.5*(x^2 + y^2) + x^2*y - y^3/3
  let x = y[0]
  let yy = y[1]
  dydt[0] = y[2]
  dydt[1] = y[3]
  dydt[2] = -x - 2.0 * x * yy
  dydt[3] = -yy - x * x + yy * yy

proc eulerRigidBodyRhs(t: float64, y: openArray[float64], dydt: var openArray[float64]) =
  ## Free rigid body Euler equations with moments I = (1.0, 2.0, 3.0)
  const
    I1 = 1.0
    I2 = 2.0
    I3 = 3.0
  dydt[0] = ((I2 - I3) / I1) * y[1] * y[2]
  dydt[1] = ((I3 - I1) / I2) * y[2] * y[0]
  dydt[2] = ((I1 - I2) / I3) * y[0] * y[1]

proc duffingRhs(t: float64, y: openArray[float64], dydt: var openArray[float64]) =
  let x = y[0]
  let v = y[1]
  dydt[0] = v
  dydt[1] = -0.04 * v - x - 0.35 * x * x * x + 0.42 * c_cos(1.25 * t)

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # 1. Kepler two-body eccentric orbit (e = 0.72), 2 full periods (T = 4*pi)
  let ecc = 0.72
  let yKepler0 = [1.0 - ecc, 0.0, 0.0, sqrtDet((1.0 + ecc) / (1.0 - ecc))]
  let e0 = 0.5 * (yKepler0[2] * yKepler0[2] + yKepler0[3] * yKepler0[3]) - 1.0 / absDet(yKepler0[0])
  let l0 = yKepler0[0] * yKepler0[3] - yKepler0[1] * yKepler0[2]

  let resKepler = integrateBs(keplerRhs, yKepler0, 0.0, 4.0 * PI, 0.25, 1e-12, 1e-13, 4000, 0.5, digest)
  let yK = resKepler.yEnd
  let rK = sqrtDet(yK[0] * yK[0] + yK[1] * yK[1])
  let eK = 0.5 * (yK[2] * yK[2] + yK[3] * yK[3]) - 1.0 / rK
  let lK = yK[0] * yK[3] - yK[1] * yK[2]
  if absDet(eK - e0) > 1e-9 or absDet(lK - l0) > 1e-9 or absDet(yK[0] - yKepler0[0]) > 1e-8:
    return 0xDEAD0001'u64
  digest = fnvMixU64(digest, uint64(resKepler.stats.acceptedSteps))
  digest = fnvMixU64(digest, uint64(resKepler.stats.rejectedSteps))
  digest = fnvMixU64(digest, uint64(resKepler.stats.maxOrderUsed))

  # 2. Henon-Heiles Hamiltonian system (chaotic-border E ~ 1/12) over t in [0, 36]
  let yHH0 = [0.0, 0.1, 0.35, 0.15]
  let hHH0 = 0.5 * (yHH0[2]*yHH0[2] + yHH0[3]*yHH0[3] + yHH0[0]*yHH0[0] + yHH0[1]*yHH0[1]) +
             yHH0[0]*yHH0[0]*yHH0[1] - (yHH0[1]*yHH0[1]*yHH0[1]) / 3.0
  let resHH = integrateBs(henonHeilesRhs, yHH0, 0.0, 36.0, 0.4, 1e-12, 1e-13, 4000, 1.0, digest)
  let yH = resHH.yEnd
  let hHH1 = 0.5 * (yH[2]*yH[2] + yH[3]*yH[3] + yH[0]*yH[0] + yH[1]*yH[1]) +
             yH[0]*yH[0]*yH[1] - (yH[1]*yH[1]*yH[1]) / 3.0
  if absDet(hHH1 - hHH0) > 1e-9:
    return 0xDEAD0002'u64
  digest = fnvMixU64(digest, uint64(resHH.stats.acceptedSteps))
  digest = fnvMixU64(digest, uint64(resHH.stats.rhsEvals))

  # 3. Free rigid body Euler equations (I = 1, 2, 3) over t in [0, 28]
  let yEul0 = [1.0, 0.35, 0.85]
  let kEul0 = 0.5 * (1.0 * yEul0[0]*yEul0[0] + 2.0 * yEul0[1]*yEul0[1] + 3.0 * yEul0[2]*yEul0[2])
  let lEul0 = 1.0 * yEul0[0]*yEul0[0] + 4.0 * yEul0[1]*yEul0[1] + 9.0 * yEul0[2]*yEul0[2]
  let resEul = integrateBs(eulerRigidBodyRhs, yEul0, 0.0, 28.0, 0.3, 1e-12, 1e-13, 4000, 1.0, digest)
  let yE = resEul.yEnd
  let kEul1 = 0.5 * (1.0 * yE[0]*yE[0] + 2.0 * yE[1]*yE[1] + 3.0 * yE[2]*yE[2])
  let lEul1 = 1.0 * yE[0]*yE[0] + 4.0 * yE[1]*yE[1] + 9.0 * yE[2]*yE[2]
  if absDet(kEul1 - kEul0) > 1e-9 or absDet(lEul1 - lEul0) > 1e-9:
    return 0xDEAD0003'u64
  digest = fnvMixU64(digest, uint64(resEul.stats.acceptedSteps))

  # 4. Forced Duffing oscillator over t in [0, 32]
  let yDuf0 = [0.25, -0.15]
  let resDuf = integrateBs(duffingRhs, yDuf0, 0.0, 32.0, 0.25, 1e-11, 1e-12, 4000, 1.0, digest)
  for v in resDuf.yEnd:
    digest = fnvMixF64(digest, v)
  digest = fnvMixU64(digest, uint64(resDuf.stats.acceptedSteps))
  digest = fnvMixU64(digest, uint64(resDuf.stats.rejectedSteps))

  digest
