proc c_sin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_exp(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_atan2(y, x: float64): float64 {.importc: "atan2", header: "<math.h>".}

const
  PI* = 3.14159265358979323846'f64

type
  GaitKind* = enum
    gkWalk
    gkTrot
    gkPace
    gkBound

  HopfCpg* = object
    x*: array[4, float64]
    y*: array[4, float64]
    theta*: array[4, array[4, float64]]       # Current phase offset matrix (phi_i - phi_j)
    targetTheta*: array[4, array[4, float64]] # Target phase offset matrix for smooth bifurcation
    alpha*: float64
    betaGain*: float64
    mu*: float64
    coupling*: float64
    omegaSwing*: float64
    dutyFactor*: float64
    targetDuty*: float64
    logisticA*: float64

  FootPose* = object
    px*: float64
    pz*: float64
    hipAngle*: float64
    kneeAngle*: float64
    isSwing*: bool

proc gaitPhases(g: GaitKind): tuple[phases: array[4, float64], duty: float64] =
  case g
  of gkWalk:
    ([0.0'f64, PI, 0.5 * PI, 1.5 * PI], 0.75'f64)
  of gkTrot:
    ([0.0'f64, PI, PI, 0.0'f64], 0.50'f64)
  of gkPace:
    ([0.0'f64, PI, 0.0'f64, PI], 0.50'f64)
  of gkBound:
    ([0.0'f64, 0.0'f64, PI, PI], 0.42'f64)

proc wrapAngle(a: float64): float64 =
  var r = a
  while r > PI: r -= 2.0 * PI
  while r < -PI: r += 2.0 * PI
  r

proc initCpg*(cpg: var HopfCpg, initialGait: GaitKind) =
  cpg.alpha = 18.0
  cpg.betaGain = 18.0
  cpg.mu = 1.0
  cpg.coupling = 4.5
  cpg.omegaSwing = 2.0 * PI * 2.2
  cpg.logisticA = 50.0

  let spec = gaitPhases(initialGait)
  cpg.dutyFactor = spec.duty
  cpg.targetDuty = spec.duty

  for i in 0 ..< 4:
    # Seed slightly off exact symmetric phases to demonstrate synchronization
    let jitter = 0.12 * float64(i) - 0.18
    cpg.x[i] = 0.85 * c_cos(spec.phases[i] + jitter)
    cpg.y[i] = 0.85 * c_sin(spec.phases[i] + jitter)
    for j in 0 ..< 4:
      let d = wrapAngle(spec.phases[i] - spec.phases[j])
      cpg.theta[i][j] = d
      cpg.targetTheta[i][j] = d

proc setTargetGait*(cpg: var HopfCpg, g: GaitKind) =
  let spec = gaitPhases(g)
  cpg.targetDuty = spec.duty
  for i in 0 ..< 4:
    for j in 0 ..< 4:
      cpg.targetTheta[i][j] = wrapAngle(spec.phases[i] - spec.phases[j])

proc evalDerivatives(
  cpg: HopfCpg,
  sx, sy: array[4, float64],
  dx, dy: var array[4, float64]
) =
  let omegaStance = ((1.0 - cpg.dutyFactor) / cpg.dutyFactor) * cpg.omegaSwing
  for i in 0 ..< 4:
    let r2 = sx[i] * sx[i] + sy[i] * sy[i]
    let diff = cpg.mu - r2

    # Clamp exponent argument for numerical safety
    var arg = cpg.logisticA * sy[i]
    if arg > 40.0: arg = 40.0
    if arg < -40.0: arg = -40.0
    let ePos = c_exp(arg)
    let eNeg = 1.0 / ePos
    let omega = (omegaStance / (eNeg + 1.0)) + (cpg.omegaSwing / (ePos + 1.0))

    var coupTerm = 0.0
    for j in 0 ..< 4:
      if i != j:
        let th = cpg.theta[i][j]
        let yTarget = sx[j] * c_sin(th) + sy[j] * c_cos(th)
        coupTerm += cpg.coupling * (yTarget - sy[i])

    dx[i] = cpg.alpha * diff * sx[i] - omega * sy[i]
    dy[i] = cpg.betaGain * diff * sy[i] + omega * sx[i] + coupTerm

proc stepCpgRk4*(cpg: var HopfCpg, dt: float64) =
  # Smoothly morph phase coupling matrix & duty factor toward target gait
  let morphAlpha = 1.0 - c_exp(-6.0 * dt)
  cpg.dutyFactor += morphAlpha * (cpg.targetDuty - cpg.dutyFactor)
  for i in 0 ..< 4:
    for j in 0 ..< 4:
      let delta = wrapAngle(cpg.targetTheta[i][j] - cpg.theta[i][j])
      cpg.theta[i][j] = wrapAngle(cpg.theta[i][j] + morphAlpha * delta)

  var k1x, k1y, k2x, k2y, k3x, k3y, k4x, k4y: array[4, float64]
  var tx, ty: array[4, float64]

  evalDerivatives(cpg, cpg.x, cpg.y, k1x, k1y)

  for i in 0 ..< 4:
    tx[i] = cpg.x[i] + 0.5 * dt * k1x[i]
    ty[i] = cpg.y[i] + 0.5 * dt * k1y[i]
  evalDerivatives(cpg, tx, ty, k2x, k2y)

  for i in 0 ..< 4:
    tx[i] = cpg.x[i] + 0.5 * dt * k2x[i]
    ty[i] = cpg.y[i] + 0.5 * dt * k2y[i]
  evalDerivatives(cpg, tx, ty, k3x, k3y)

  for i in 0 ..< 4:
    tx[i] = cpg.x[i] + dt * k3x[i]
    ty[i] = cpg.y[i] + dt * k3y[i]
  evalDerivatives(cpg, tx, ty, k4x, k4y)

  for i in 0 ..< 4:
    cpg.x[i] += (dt / 6.0) * (k1x[i] + 2.0 * k2x[i] + 2.0 * k3x[i] + k4x[i])
    cpg.y[i] += (dt / 6.0) * (k1y[i] + 2.0 * k2y[i] + 2.0 * k3y[i] + k4y[i])

proc legPhaseDiff*(cpg: HopfCpg, i, j: int): float64 =
  let pi = c_atan2(cpg.y[i], cpg.x[i])
  let pj = c_atan2(cpg.y[j], cpg.x[j])
  wrapAngle(pi - pj)

proc mapFootAndLegIk*(cpg: HopfCpg, leg: int, strideHalfLen, liftHeight: float64): FootPose =
  let xi = cpg.x[leg]
  let yi = cpg.y[leg]
  let px = -strideHalfLen * xi
  let swing = yi > 0.0
  let pz = -0.32 + (if swing: liftHeight * yi else: -0.008 * (-yi))

  # Analytic 2-link sagittal leg IK (thigh L1=0.22m, shin L2=0.22m)
  let l1 = 0.22
  let l2 = 0.22
  var r2 = px * px + pz * pz
  let maxR = (l1 + l2) * 0.98
  if r2 > maxR * maxR: r2 = maxR * maxR
  var cosK = (r2 - l1 * l1 - l2 * l2) / (2.0 * l1 * l2)
  if cosK > 1.0: cosK = 1.0
  if cosK < -1.0: cosK = -1.0
  let sinK = c_sqrt(1.0 - cosK * cosK)
  let knee = -c_atan2(sinK, cosK)
  let hip = c_atan2(px, -pz) - c_atan2(l2 * sinK, l1 + l2 * cosK)

  FootPose(px: px, pz: pz, hipAngle: hip, kneeAngle: knee, isSwing: swing)
