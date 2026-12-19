import std/math
import kerr_metric

proc kerrBranchClassify*(r, rH, th, delta: float64): int32 {.importc: "kerr_branch_classify", cdecl.}
proc kerrTailSum*(arr: ptr float64, n: int32): float64 {.importc: "kerr_tail_sum", cdecl.}

type
  RayOutcome* = object
    kind*: int32         # 0 = horizon captured, 1 = disk hit, 2 = escaped
    intensity*: float64
    redshift*: float64
    carterDrift*: float64
    phiFinal*: float64
    diskCrossings*: int32

proc addScaled(a, b: GeodesicState, h: float64): GeodesicState {.inline.} =
  GeodesicState(
    r: a.r + h * b.r,
    th: a.th + h * b.th,
    phi: a.phi + h * b.phi,
    pr: a.pr + h * b.pr,
    pth: a.pth + h * b.pth
  )

proc rk4Step*(s: GeodesicState, kp: KerrParams, eConst, lzConst, h: float64): GeodesicState =
  let k1 = kerrRhs(s, kp, eConst, lzConst)
  let k2 = kerrRhs(addScaled(s, k1, 0.5 * h), kp, eConst, lzConst)
  let k3 = kerrRhs(addScaled(s, k2, 0.5 * h), kp, eConst, lzConst)
  let k4 = kerrRhs(addScaled(s, k3, h), kp, eConst, lzConst)
  let h6 = h / 6.0
  result = GeodesicState(
    r: s.r + h6 * (k1.r + 2.0 * k2.r + 2.0 * k3.r + k4.r),
    th: s.th + h6 * (k1.th + 2.0 * k2.th + 2.0 * k3.th + k4.th),
    phi: s.phi + h6 * (k1.phi + 2.0 * k2.phi + 2.0 * k3.phi + k4.phi),
    pr: s.pr + h6 * (k1.pr + 2.0 * k2.pr + 2.0 * k3.pr + k4.pr),
    pth: s.pth + h6 * (k1.pth + 2.0 * k2.pth + 2.0 * k3.pth + k4.pth)
  )

proc traceKerrRay*(
  alphaScreen, betaScreen: float64,
  rObs, thObs: float64,
  kp: KerrParams,
  rDiskOuter, rEscape: float64
): RayOutcome =
  let m = kp.mass
  let a = kp.spin
  let ct = cos(thObs)
  let st = sin(thObs)
  let sigma = rObs * rObs + a * a * ct * ct
  let delta = rObs * rObs - 2.0 * m * rObs + a * a
  let r2a2 = rObs * rObs + a * a
  let bigA = r2a2 * r2a2 - a * a * delta * st * st

  # Bardeen ZAMO tetrad mapping screen impact parameters (alpha, beta) -> covariant photon momentum
  let eLapse = sqrt((sigma * delta) / bigA)
  let omegaZamo = (2.0 * m * a * rObs) / bigA
  let ePhiNorm = sqrt(bigA / sigma) * st

  # Photon direction in local ZAMO sky (pointing inward toward black hole)
  let normFactor = 1.0 / sqrt(rObs * rObs + alphaScreen * alphaScreen + betaScreen * betaScreen)
  let nR = -rObs * normFactor
  let nTh = -betaScreen * normFactor
  let nPhi = alphaScreen * normFactor

  # Covariant momenta for photon with local ZAMO energy = 1
  let pPhi = ePhiNorm * nPhi
  let eConst = eLapse + omegaZamo * pPhi
  let lzConst = pPhi
  let pr0 = sqrt(sigma / delta) * nR
  let pth0 = sqrt(sigma) * nTh

  var s = GeodesicState(r: rObs, th: thObs, phi: 0.0, pr: pr0, pth: pth0)
  let qInit = carterConstant(s, a, eConst, lzConst)

  var totalIntensity = 0.0
  var lastRedshift = 1.0
  var maxQDrift = 0.0
  var crossings: int32 = 0
  var hitKind: int32 = 2

  for step in 0 ..< 320:
    let dCur = s.r * s.r - 2.0 * m * s.r + a * a
    let cls = kerrBranchClassify(s.r, kp.rHorizon, s.th, dCur)
    if cls == 1:
      hitKind = 0
      break
    if s.r > rEscape and s.pr > 0.0:
      if crossings == 0:
        hitKind = 2
      break

    # Adaptive affine step proportional to proximity to horizon
    let stepScale = clamp(0.08 * (s.r - kp.rHorizon * 0.96), 0.015, 0.95)
    let nextS = rk4Step(s, kp, eConst, lzConst, stepScale)

    # Check equatorial accretion disk crossing (th crosses PI/2)
    let dPrev = s.th - 0.5 * PI
    let dNext = nextS.th - 0.5 * PI
    if (dPrev <= 0.0 and dNext > 0.0) or (dPrev >= 0.0 and dNext < 0.0):
      let frac = abs(dPrev) / max(1.0e-12, abs(dPrev) + abs(dNext))
      let rCross = s.r + frac * (nextS.r - s.r)
      if rCross >= kp.rIsco and rCross <= rDiskOuter:
        crossings += 1
        # Relativistic Keplerian angular velocity Omega = 1 / (r^(3/2) + a)
        let omegaKep = 1.0 / (pow(rCross, 1.5) + a)
        let uT = 1.0 / sqrt(max(1.0e-4, 1.0 - 3.0 * m / rCross + 2.0 * a * sqrt(m) / pow(rCross, 1.5)))
        let bImpact = lzConst / max(1.0e-8, eConst)
        let gFactor = clamp(1.0 / (uT * max(0.08, 1.0 - omegaKep * bImpact)), 0.05, 3.2)
        let flux = novikovThorneFlux(rCross, kp.rIsco, m, a)
        let atten = if crossings == 1: 1.0 else: 0.42
        totalIntensity += atten * flux * pow(gFactor, 4.0)
        if crossings == 1:
          lastRedshift = gFactor
          hitKind = 1

    s = nextS
    # Keep theta inside (0, PI) smoothly via polar reflection
    if s.th < 1.0e-4:
      s.th = 2.0e-4 - s.th
      s.pth = -s.pth
    elif s.th > PI - 1.0e-4:
      s.th = 2.0 * (PI - 1.0e-4) - s.th
      s.pth = -s.pth

    if (step and 15) == 15:
      let qCur = carterConstant(s, a, eConst, lzConst)
      let drift = abs(qCur - qInit) / (abs(qInit) + 1.0)
      if drift > maxQDrift:
        maxQDrift = drift

  if hitKind == 2 and totalIntensity == 0.0:
    # Gravitationally lensed background starfield / Einstein ring modulation
    let b2 = alphaScreen * alphaScreen + betaScreen * betaScreen
    let ringBoost = exp(-0.08 * abs(sqrt(b2) - 5.2))
    totalIntensity = 0.04 * (1.0 + 0.5 * cos(4.0 * s.phi)) + 0.12 * ringBoost

  result = RayOutcome(
    kind: hitKind,
    intensity: totalIntensity,
    redshift: lastRedshift,
    carterDrift: maxQDrift,
    phiFinal: s.phi,
    diskCrossings: crossings
  )
