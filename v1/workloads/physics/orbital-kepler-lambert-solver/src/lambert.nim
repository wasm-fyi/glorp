{.push checks: off.}

import vec3
import stumpff

type
  LambertResult* = object
    v1*, v2*: Vec3
    a*, e*: float64
    z*: float64
    iters*: int32
    converged*: bool

proc evalLambertF(z, r1, r2, aParam, sqMuDt: float64;
                  yOut, fOut, dfOut: var float64): bool =
  let (c, s) = stumpffCS(z)
  if c <= 1.0e-15:
    return false
  let sqC = c_sqrt(c)
  let y = r1 + r2 + aParam * (z * s - 1.0) / sqC
  if y <= 1.0e-15:
    return false

  let sqY = c_sqrt(y)
  let x = sqY / sqC
  let x3 = x * x * x
  let f = x3 * s + aParam * sqY - sqMuDt

  var df: float64
  if c_fabs(z) > 1.0e-5:
    let (dc, ds) = stumpffDerivs(z, c, s)
    let term1 = x3 * (ds - (1.5 * s * dc) / c)
    let term2 = 0.125 * aParam * ((3.0 * s * sqY) / c + aParam / x)
    # Use standard Vallado derivative form directly:
    let dfVallado = x3 * ((0.5 / z) * (c - 1.5 * s / c) + 0.75 * s * s / c) +
                    0.125 * aParam * (3.0 * s * sqY / c + aParam / x)
    df = dfVallado
    discard term1
    discard term2
  else:
    df = (c_sqrt(2.0) / 40.0) * (y * sqY) +
         0.125 * aParam * (sqY + aParam * c_sqrt(0.5 / y))

  yOut = y
  fOut = f
  dfOut = df
  true

proc solveLambert*(r1Vec, r2Vec: Vec3; dt, mu: float64; prograde: bool): LambertResult =
  result.converged = false
  if dt <= 0.0 or mu <= 0.0:
    return

  let r1 = norm(r1Vec)
  let r2 = norm(r2Vec)
  let cosDnu = dot(r1Vec, r2Vec) / (r1 * r2)
  let crossVec = cross(r1Vec, r2Vec)

  var dm = 1.0
  if prograde:
    if crossVec.z < 0.0:
      dm = -1.0
  else:
    if crossVec.z >= 0.0:
      dm = -1.0

  let onePlusCos = 1.0 + cosDnu
  if onePlusCos <= 1.0e-12:
    return
  let aParam = dm * c_sqrt(r1 * r2 * onePlusCos)
  if c_fabs(aParam) <= 1.0e-12:
    return

  let sqMu = c_sqrt(mu)
  let sqMuDt = sqMu * dt

  # Bracket [zLo, zHi] for single-revolution branch (z < 4*pi^2)
  var zLo = -4.0 * PI * PI
  var zHi = 4.0 * PI * PI - 1.0e-4

  # Shrink zLo upward until y(zLo) > 0 and F(zLo) < 0
  var yTmp, fTmp, dfTmp: float64
  while zLo < 0.0:
    if evalLambertF(zLo, r1, r2, aParam, sqMuDt, yTmp, fTmp, dfTmp):
      if fTmp <= 0.0:
        break
    zLo = 0.5 * zLo

  # If zLo reached near 0 without F <= 0, tighten lower bracket further
  if not evalLambertF(zLo, r1, r2, aParam, sqMuDt, yTmp, fTmp, dfTmp) or fTmp > 0.0:
    var probe = -0.5
    for k in 0 ..< 40:
      if evalLambertF(probe, r1, r2, aParam, sqMuDt, yTmp, fTmp, dfTmp) and fTmp <= 0.0:
        zLo = probe
        break
      probe *= 2.0

  # Ensure zHi has F(zHi) >= 0 (F is monotonically increasing in z for single-rev)
  for k in 0 ..< 40:
    if evalLambertF(zHi, r1, r2, aParam, sqMuDt, yTmp, fTmp, dfTmp):
      if fTmp >= 0.0:
        break
    zHi = zHi + 0.5 * (4.0 * PI * PI - zHi)

  var z = 0.0
  if not evalLambertF(z, r1, r2, aParam, sqMuDt, yTmp, fTmp, dfTmp):
    z = 0.5 * (zLo + zHi)

  # Safeguarded Halley root-finding loop (3rd-order convergence)
  var yFinal = 0.0
  var it = 0'i32
  while it < 64:
    it += 1
    var y, f, df: float64
    if not evalLambertF(z, r1, r2, aParam, sqMuDt, y, f, df):
      z = 0.5 * (zLo + zHi)
      continue

    if f < 0.0:
      zLo = z
    else:
      zHi = z

    if c_fabs(f) < 1.0e-11 * (1.0 + sqMuDt):
      yFinal = y
      result.converged = true
      break

    # Estimate second derivative F''(z) via symmetric central difference on F'(z)
    let eps = 1.0e-5 * (1.0 + c_fabs(z))
    var yP, fP, dfP, yM, fM, dfM: float64
    var d2f = 0.0
    var haveD2 = false
    if evalLambertF(z + eps, r1, r2, aParam, sqMuDt, yP, fP, dfP) and
       evalLambertF(z - eps, r1, r2, aParam, sqMuDt, yM, fM, dfM):
      d2f = (dfP - dfM) / (2.0 * eps)
      haveD2 = true

    var zNext: float64
    if c_fabs(df) > 1.0e-16:
      if haveD2:
        let denom = 2.0 * df * df - f * d2f
        if c_fabs(denom) > 1.0e-16:
          zNext = z - (2.0 * f * df) / denom
        else:
          zNext = z - f / df
      else:
        zNext = z - f / df
    else:
      zNext = 0.5 * (zLo + zHi)

    # Safeguard against leaving bracket or entering invalid y <= 0 domain
    if zNext <= zLo or zNext >= zHi:
      zNext = 0.5 * (zLo + zHi)

    if c_fabs(zNext - z) < 1.0e-13 * (1.0 + c_fabs(z)):
      var yCheck, fCheck, dfCheck: float64
      if evalLambertF(zNext, r1, r2, aParam, sqMuDt, yCheck, fCheck, dfCheck):
        yFinal = yCheck
        z = zNext
        result.converged = true
        break

    z = zNext

  if not result.converged:
    var yCheck, fCheck, dfCheck: float64
    if evalLambertF(z, r1, r2, aParam, sqMuDt, yCheck, fCheck, dfCheck):
      yFinal = yCheck
      result.converged = c_fabs(fCheck) < 1.0e-6 * (1.0 + sqMuDt)

  if not result.converged or yFinal <= 0.0:
    return

  let fLag = 1.0 - yFinal / r1
  let gLag = aParam * c_sqrt(yFinal / mu)
  let gDotLag = 1.0 - yFinal / r2
  if c_fabs(gLag) <= 1.0e-16:
    result.converged = false
    return

  result.v1 = (1.0 / gLag) * (r2Vec - fLag * r1Vec)
  result.v2 = (1.0 / gLag) * (gDotLag * r2Vec - r1Vec)
  result.z = z
  result.iters = it

  let inv = computeInvariants(r1Vec, result.v1, mu)
  result.e = inv.ecc
  if c_fabs(inv.energy) > 1.0e-15:
    result.a = -mu / (2.0 * inv.energy)
  else:
    result.a = 1.0e30

proc propagateKeplerUniversal*(r0, v0: Vec3; dt, mu: float64): tuple[r: Vec3, v: Vec3] =
  ## Universal-variable Kepler propagator to cross-check Lambert boundary solution.
  let r0m = norm(r0)
  let v02 = norm2(v0)
  let vr0 = dot(r0, v0) / r0m
  let alpha = 2.0 / r0m - v02 / mu
  let sqMu = c_sqrt(mu)

  var chi: float64
  if alpha > 1.0e-6:
    chi = sqMu * dt * alpha
  elif alpha < -1.0e-6:
    let a = 1.0 / alpha
    let sgn = if dt >= 0.0: 1.0 else: -1.0
    let arg = -2.0 * mu * alpha * dt / (dot(r0, v0) + sgn * c_sqrt(-mu * a) * (1.0 - r0m * alpha))
    let absArg = c_fabs(arg)
    if absArg > 1.0e-8:
      # ln(|arg|) via simple Newton or initial guess
      chi = sgn * c_sqrt(-a) * 1.0
    else:
      chi = sqMu * dt / r0m
  else:
    chi = sqMu * dt / r0m

  for it in 0 ..< 48:
    let z = alpha * chi * chi
    let (c, s) = stumpffCS(z)
    let chi2 = chi * chi
    let chi3 = chi2 * chi
    let f = (r0m * vr0 / sqMu) * chi2 * c + (1.0 - alpha * r0m) * chi3 * s + r0m * chi - sqMu * dt
    let df = (r0m * vr0 / sqMu) * chi * (1.0 - alpha * chi2 * s) + (1.0 - alpha * r0m) * chi2 * c + r0m
    let step = f / df
    chi -= step
    if c_fabs(step) < 1.0e-12 * (1.0 + c_fabs(chi)):
      break

  let z = alpha * chi * chi
  let (c, s) = stumpffCS(z)
  let chi2 = chi * chi
  let chi3 = chi2 * chi

  let fLag = 1.0 - (chi2 / r0m) * c
  let gLag = dt - (1.0 / sqMu) * chi3 * s
  let rVec = fLag * r0 + gLag * v0
  let rMag = norm(rVec)

  let fDot = (sqMu / (rMag * r0m)) * (alpha * chi3 * s - chi)
  let gDot = 1.0 - (chi2 / rMag) * c
  let vVec = fDot * r0 + gDot * v0
  result = (r: rVec, v: vVec)

{.pop.}
