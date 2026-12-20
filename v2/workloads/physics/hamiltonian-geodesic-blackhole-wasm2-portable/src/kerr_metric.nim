import std/math

type
  GeodesicState* = object
    r*: float64
    th*: float64
    phi*: float64
    pr*: float64
    pth*: float64

  KerrParams* = object
    mass*: float64
    spin*: float64
    rHorizon*: float64
    rIsco*: float64

proc safeCbrt(x: float64): float64 {.inline.} =
  if x >= 0.0: pow(x, 1.0 / 3.0) else: -pow(-x, 1.0 / 3.0)

proc initKerrParams*(mass, spin: float64): KerrParams =
  let a = spin
  let rH = mass + sqrt(mass * mass - a * a)
  # Exact Bardeen-Press-Teukolsky prograde ISCO radius
  let aOverM = a / mass
  let z1 = 1.0 + safeCbrt(1.0 - aOverM * aOverM) * (safeCbrt(1.0 + aOverM) + safeCbrt(1.0 - aOverM))
  let z2 = sqrt(3.0 * aOverM * aOverM + z1 * z1)
  let rIsco = mass * (3.0 + z2 - sqrt((3.0 - z1) * (3.0 + z1 + 2.0 * z2)))
  result = KerrParams(mass: mass, spin: a, rHorizon: rH, rIsco: rIsco)

proc carterConstant*(s: GeodesicState, a, eConst, lzConst: float64): float64 {.inline.} =
  let c = cos(s.th)
  let sn = sin(s.th)
  let s2 = max(1.0e-12, sn * sn)
  s.pth * s.pth + c * c * ((lzConst * lzConst) / s2 - a * a * eConst * eConst)

proc hamiltonianValue*(s: GeodesicState, kp: KerrParams, eConst, lzConst: float64): float64 =
  let m = kp.mass
  let a = kp.spin
  let r = s.r
  let ct = cos(s.th)
  let st = sin(s.th)
  let st2 = max(1.0e-12, st * st)
  let sigma = r * r + a * a * ct * ct
  let delta = r * r - 2.0 * m * r + a * a
  let r2a2 = r * r + a * a
  let bigA = r2a2 * r2a2 - a * a * delta * st2

  let gtt = -bigA / (sigma * delta)
  let gtphi = -(2.0 * m * a * r) / (sigma * delta)
  let gphiphi = (delta - a * a * st2) / (sigma * delta * st2)
  let grr = delta / sigma
  let gthth = 1.0 / sigma

  let pt = -eConst
  let pphi = lzConst
  0.5 * (gtt * pt * pt + 2.0 * gtphi * pt * pphi + gphiphi * pphi * pphi +
         grr * s.pr * s.pr + gthth * s.pth * s.pth)

proc kerrRhs*(s: GeodesicState, kp: KerrParams, eConst, lzConst: float64): GeodesicState =
  ## Exact Hamiltonian equations of motion in Boyer-Lindquist coordinates:
  ## dq^mu/dlambda = dH/dp_mu,  dp_mu/dlambda = -dH/dq^mu
  let m = kp.mass
  let a = kp.spin
  let r = s.r
  let th = clamp(s.th, 1.0e-5, PI - 1.0e-5)
  let ct = cos(th)
  let st = sin(th)
  let st2 = max(1.0e-10, st * st)

  let a2 = a * a
  let r2 = r * r
  let sigma = r2 + a2 * ct * ct
  let delta = r2 - 2.0 * m * r + a2
  let invSigma = 1.0 / sigma
  let invSigma2 = invSigma * invSigma
  let invDelta = 1.0 / max(1.0e-9, delta)

  # Separate R(r) and Theta(theta) parts via H = (1/(2 Sigma)) * (delta * pr^2 + pth^2 - R_num/delta + Theta_num)
  # Wait: exact contravariant metric Hamiltonian H = (1/(2 Sigma)) [ Delta pr^2 + pth^2 + V_eff(r, th) ]
  # where V_eff(r, th) = -((r^2+a^2)*E - a*Lz)^2 / Delta + (Lz/sin(th) - a*E*sin(th))^2
  let pTerm = (r2 + a2) * eConst - a * lzConst
  let tTerm = lzConst / st - a * eConst * st

  let drDt = delta * s.pr * invSigma
  let dthDt = s.pth * invSigma
  let dphiDt = (a * pTerm * invDelta + tTerm / st) * invSigma

  # -dH/dr = -(1/2) * d/dr [ (Delta pr^2 + pth^2 - P^2/Delta + T^2) / Sigma ]
  let numInner = delta * s.pr * s.pr + s.pth * s.pth - pTerm * pTerm * invDelta + tTerm * tTerm
  let dSigmaDr = 2.0 * r
  let dDeltaDr = 2.0 * r - 2.0 * m
  let dPDr = 2.0 * r * eConst
  let dNumDr = dDeltaDr * s.pr * s.pr -
               (2.0 * pTerm * dPDr * delta - pTerm * pTerm * dDeltaDr) * (invDelta * invDelta)
  let dprDt = -0.5 * (dNumDr * invSigma - numInner * dSigmaDr * invSigma2)

  # -dH/dtheta
  let dSigmaDth = -2.0 * a2 * ct * st
  let dTDth = -(lzConst * ct) / st2 - a * eConst * ct
  let dNumDth = 2.0 * tTerm * dTDth
  let dpthDt = -0.5 * (dNumDth * invSigma - numInner * dSigmaDth * invSigma2)

  result = GeodesicState(r: drDt, th: dthDt, phi: dphiDt, pr: dprDt, pth: dpthDt)

proc novikovThorneFlux*(r, rIsco, mass, a: float64): float64 {.inline.} =
  if r <= rIsco * 1.001:
    return 0.0
  let x = sqrt(r / mass)
  let x0 = sqrt(rIsco / mass)
  let aStar = a / mass
  let denom = x * x * x - 3.0 * x + 2.0 * aStar
  if denom <= 1.0e-6:
    return 0.0
  let f = max(0.0, 1.0 - x0 / x)
  # Smooth relativistic emissivity profile peaking near ~1.4 * r_ISCO
  (f / (r * r * r * denom)) * 1000.0
