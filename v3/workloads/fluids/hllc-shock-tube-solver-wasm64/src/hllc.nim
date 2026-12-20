{.push checks: off.}

import eos

## Toro (1994) HLLC Riemann solver along X-direction for normal velocity u and tangential velocity v.
proc hllcFluxX*(wL, wR: PrimState): ConsState =
  let cL = soundSpeed(wL)
  let cR = soundSpeed(wR)

  # Pressure-based wave speed estimate (Toro PVRS + Roe-like bounds)
  let rhoBar = 0.5'f32 * (wL.rho + wR.rho)
  let cBar = 0.5'f32 * (cL + cR)
  let pStar = max(0.0'f32, 0.5'f32 * (wL.p + wR.p) - 0.5'f32 * (wR.u - wL.u) * rhoBar * cBar)

  let qL = if pStar <= wL.p: 1.0'f32 else:
    sqrtf(1.0'f32 + ((GAMMA + 1.0'f32) / (2.0'f32 * GAMMA)) * (pStar / wL.p - 1.0'f32))
  let qR = if pStar <= wR.p: 1.0'f32 else:
    sqrtf(1.0'f32 + ((GAMMA + 1.0'f32) / (2.0'f32 * GAMMA)) * (pStar / wR.p - 1.0'f32))

  let sL = min(wL.u - cL * qL, wR.u - cR)
  let sR = max(wR.u + cR * qR, wL.u + cL)

  if sL >= 0.0'f32:
    return eulerFluxX(wL)
  if sR <= 0.0'f32:
    return eulerFluxX(wR)

  let num = wR.p - wL.p + wL.rho * wL.u * (sL - wL.u) - wR.rho * wR.u * (sR - wR.u)
  let den = wL.rho * (sL - wL.u) - wR.rho * (sR - wR.u)
  let sStar = if fabsf(den) < 1e-9'f32: 0.5'f32 * (wL.u + wR.u) else: num / den

  if sStar >= 0.0'f32:
    let uL = primToCons(wL)
    let fL = eulerFluxX(wL)
    let denom = sL - sStar
    let factor = if fabsf(denom) < 1e-9'f32: 1.0'f32 else: wL.rho * (sL - wL.u) / denom
    let eStar = uL.energy / wL.rho + (sStar - wL.u) * (sStar + wL.p / (wL.rho * (sL - wL.u)))
    let uStarL = ConsState(
      rho: factor,
      rhou: factor * sStar,
      rhov: factor * wL.v,
      energy: factor * eStar,
    )
    return ConsState(
      rho: fL.rho + sL * (uStarL.rho - uL.rho),
      rhou: fL.rhou + sL * (uStarL.rhou - uL.rhou),
      rhov: fL.rhov + sL * (uStarL.rhov - uL.rhov),
      energy: fL.energy + sL * (uStarL.energy - uL.energy),
    )
  else:
    let uR = primToCons(wR)
    let fR = eulerFluxX(wR)
    let denom = sR - sStar
    let factor = if fabsf(denom) < 1e-9'f32: 1.0'f32 else: wR.rho * (sR - wR.u) / denom
    let eStar = uR.energy / wR.rho + (sStar - wR.u) * (sStar + wR.p / (wR.rho * (sR - wR.u)))
    let uStarR = ConsState(
      rho: factor,
      rhou: factor * sStar,
      rhov: factor * wR.v,
      energy: factor * eStar,
    )
    return ConsState(
      rho: fR.rho + sR * (uStarR.rho - uR.rho),
      rhou: fR.rhou + sR * (uStarR.rhou - uR.rhou),
      rhov: fR.rhov + sR * (uStarR.rhov - uR.rhov),
      energy: fR.energy + sR * (uStarR.energy - uR.energy),
    )

## Rotated HLLC flux along Y-direction (swaps u <-> v and rhou <-> rhov).
proc hllcFluxY*(wB, wT: PrimState): ConsState {.inline.} =
  let rotB = PrimState(rho: wB.rho, u: wB.v, v: wB.u, p: wB.p)
  let rotT = PrimState(rho: wT.rho, u: wT.v, v: wT.u, p: wT.p)
  let fRot = hllcFluxX(rotB, rotT)
  ConsState(
    rho: fRot.rho,
    rhou: fRot.rhov,
    rhov: fRot.rhou,
    energy: fRot.energy,
  )
