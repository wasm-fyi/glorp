{.push checks: off.}

import eos

type
  SlopeLimiter* = enum
    slMinmod
    slVanLeer
    slSuperbee

proc minmod2(a, b: float32): float32 {.inline.} =
  if a * b <= 0.0'f32:
    return 0.0'f32
  if fabsf(a) < fabsf(b): a else: b

proc maxmod2(a, b: float32): float32 {.inline.} =
  if a * b <= 0.0'f32:
    return 0.0'f32
  if fabsf(a) > fabsf(b): a else: b

proc limitSlope*(dl, dr: float32, kind: SlopeLimiter): float32 {.inline.} =
  if dl * dr <= 0.0'f32:
    return 0.0'f32
  case kind
  of slMinmod:
    result = minmod2(dl, dr)
  of slVanLeer:
    let denom = dl + dr
    if fabsf(denom) < 1e-12'f32:
      result = 0.0'f32
    else:
      result = (2.0'f32 * dl * dr) / denom
  of slSuperbee:
    let s1 = minmod2(2.0'f32 * dl, dr)
    let s2 = minmod2(dl, 2.0'f32 * dr)
    result = maxmod2(s1, s2)

proc limitPrimSlope*(wm, w0, wp: PrimState, kind: SlopeLimiter): PrimState {.inline.} =
  PrimState(
    rho: limitSlope(w0.rho - wm.rho, wp.rho - w0.rho, kind),
    u: limitSlope(w0.u - wm.u, wp.u - w0.u, kind),
    v: limitSlope(w0.v - wm.v, wp.v - w0.v, kind),
    p: limitSlope(w0.p - wm.p, wp.p - w0.p, kind),
  )

## MUSCL-Hancock half-step primitive predictor along X: evolves left & right cell-face states by dt/(2*dx).
proc musclReconstructX*(
    w0: PrimState,
    slope: PrimState,
    halfDtOverDx: float32,
    outLeft: var PrimState,
    outRight: var PrimState,
) {.inline.} =
  # Spatial extrapolation to cell faces: wL = w0 - 0.5*slope (left face), wR = w0 + 0.5*slope (right face)
  let rhoL0 = max(w0.rho - 0.5'f32 * slope.rho, RHO_FLOOR)
  let uL0 = w0.u - 0.5'f32 * slope.u
  let vL0 = w0.v - 0.5'f32 * slope.v
  let pL0 = max(w0.p - 0.5'f32 * slope.p, P_FLOOR)

  let rhoR0 = max(w0.rho + 0.5'f32 * slope.rho, RHO_FLOOR)
  let uR0 = w0.u + 0.5'f32 * slope.u
  let vR0 = w0.v + 0.5'f32 * slope.v
  let pR0 = max(w0.p + 0.5'f32 * slope.p, P_FLOOR)

  # Characteristic predictor update dW/dt = -A_prim * dW/dx
  let rhoC2 = GAMMA * w0.p
  let dRho = -halfDtOverDx * (w0.u * slope.rho + w0.rho * slope.u)
  let dU = -halfDtOverDx * (w0.u * slope.u + slope.p / w0.rho)
  let dV = -halfDtOverDx * (w0.u * slope.v)
  let dP = -halfDtOverDx * (rhoC2 * slope.u + w0.u * slope.p)

  outLeft = PrimState(
    rho: max(rhoL0 + dRho, RHO_FLOOR),
    u: uL0 + dU,
    v: vL0 + dV,
    p: max(pL0 + dP, P_FLOOR),
  )
  outRight = PrimState(
    rho: max(rhoR0 + dRho, RHO_FLOOR),
    u: uR0 + dU,
    v: vR0 + dV,
    p: max(pR0 + dP, P_FLOOR),
  )

## MUSCL-Hancock half-step primitive predictor along Y.
proc musclReconstructY*(
    w0: PrimState,
    slope: PrimState,
    halfDtOverDy: float32,
    outBottom: var PrimState,
    outTop: var PrimState,
) {.inline.} =
  let rhoB0 = max(w0.rho - 0.5'f32 * slope.rho, RHO_FLOOR)
  let uB0 = w0.u - 0.5'f32 * slope.u
  let vB0 = w0.v - 0.5'f32 * slope.v
  let pB0 = max(w0.p - 0.5'f32 * slope.p, P_FLOOR)

  let rhoT0 = max(w0.rho + 0.5'f32 * slope.rho, RHO_FLOOR)
  let uT0 = w0.u + 0.5'f32 * slope.u
  let vT0 = w0.v + 0.5'f32 * slope.v
  let pT0 = max(w0.p + 0.5'f32 * slope.p, P_FLOOR)

  let rhoC2 = GAMMA * w0.p
  let dRho = -halfDtOverDy * (w0.v * slope.rho + w0.rho * slope.v)
  let dU = -halfDtOverDy * (w0.v * slope.u)
  let dV = -halfDtOverDy * (w0.v * slope.v + slope.p / w0.rho)
  let dP = -halfDtOverDy * (rhoC2 * slope.v + w0.v * slope.p)

  outBottom = PrimState(
    rho: max(rhoB0 + dRho, RHO_FLOOR),
    u: uB0 + dU,
    v: vB0 + dV,
    p: max(pB0 + dP, P_FLOOR),
  )
  outTop = PrimState(
    rho: max(rhoT0 + dRho, RHO_FLOOR),
    u: uT0 + dU,
    v: vT0 + dV,
    p: max(pT0 + dP, P_FLOOR),
  )
