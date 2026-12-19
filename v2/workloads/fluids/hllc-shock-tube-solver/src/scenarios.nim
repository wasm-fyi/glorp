{.push checks: off.}

import eos
import muscl
import hllc

const
  N1D* = 256
  NX2D* = 64
  NY2D* = 48
  CELLS2D* = NX2D * NY2D

type
  BoundaryKind* = enum
    bkTransmissive
    bkReflecting

  ShockTube1D* = object
    u*: array[N1D, ConsState]
    uNext*: array[N1D, ConsState]
    w*: array[N1D, PrimState]
    faceL*: array[N1D, PrimState]
    faceR*: array[N1D, PrimState]
    flux*: array[N1D + 1, ConsState]
    dx*: float32
    bc*: BoundaryKind
    limiter*: SlopeLimiter

  Grid2D* = object
    u*: array[CELLS2D, ConsState]
    uNext*: array[CELLS2D, ConsState]
    w*: array[CELLS2D, PrimState]
    faceL*: array[CELLS2D, PrimState]
    faceR*: array[CELLS2D, PrimState]
    fluxX*: array[(NX2D + 1) * NY2D, ConsState]
    fluxY*: array[NX2D * (NY2D + 1), ConsState]
    dx*: float32
    dy*: float32

var
  gTube*: ShockTube1D
  gGrid2D*: Grid2D

proc initTube1D*(t: var ShockTube1D, kind: int32) =
  t.dx = 1.0'f32 / float32(N1D)
  for i in 0 ..< N1D:
    let x = (float32(i) + 0.5'f32) * t.dx
    var w: PrimState
    case kind
    of 0: # Toro Test 1: Sod Shock Tube
      t.bc = bkTransmissive
      t.limiter = slVanLeer
      w = if x < 0.5'f32:
        PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 1.0'f32)
      else:
        PrimState(rho: 0.125'f32, u: 0.0'f32, v: 0.0'f32, p: 0.1'f32)
    of 1: # Toro Test 2: 123 Double Rarefaction
      t.bc = bkTransmissive
      t.limiter = slMinmod
      w = if x < 0.5'f32:
        PrimState(rho: 1.0'f32, u: -2.0'f32, v: 0.0'f32, p: 0.4'f32)
      else:
        PrimState(rho: 1.0'f32, u: 2.0'f32, v: 0.0'f32, p: 0.4'f32)
    of 2: # Toro Test 3: Strong Blast Wave (10^5 pressure jump)
      t.bc = bkTransmissive
      t.limiter = slVanLeer
      w = if x < 0.5'f32:
        PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 1000.0'f32)
      else:
        PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 0.01'f32)
    else: # Woodward-Colella Interacting Blast Waves
      t.bc = bkReflecting
      t.limiter = slSuperbee
      if x < 0.1'f32:
        w = PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 1000.0'f32)
      elif x < 0.9'f32:
        w = PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 0.01'f32)
      else:
        w = PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 100.0'f32)
    t.w[i] = w
    t.u[i] = primToCons(w)

proc ghostLeft(w0: PrimState, bc: BoundaryKind): PrimState {.inline.} =
  if bc == bkReflecting:
    PrimState(rho: w0.rho, u: -w0.u, v: w0.v, p: w0.p)
  else:
    w0

proc ghostRight(wN: PrimState, bc: BoundaryKind): PrimState {.inline.} =
  if bc == bkReflecting:
    PrimState(rho: wN.rho, u: -wN.u, v: wN.v, p: wN.p)
  else:
    wN

proc stepTube1D*(t: var ShockTube1D, cfl: float32): float32 =
  var maxWave = 1e-4'f32
  for i in 0 ..< N1D:
    let w = consToPrim(t.u[i])
    t.w[i] = w
    let spd = fabsf(w.u) + soundSpeed(w)
    if spd > maxWave: maxWave = spd

  let dt = cfl * t.dx / maxWave
  let dtOverDx = dt / t.dx
  let halfDtOverDx = 0.5'f32 * dtOverDx

  for i in 0 ..< N1D:
    let wm = if i == 0: ghostLeft(t.w[0], t.bc) else: t.w[i - 1]
    let wp = if i == N1D - 1: ghostRight(t.w[N1D - 1], t.bc) else: t.w[i + 1]
    let slope = limitPrimSlope(wm, t.w[i], wp, t.limiter)
    musclReconstructX(t.w[i], slope, halfDtOverDx, t.faceL[i], t.faceR[i])

  # Boundary and interior Riemann fluxes
  t.flux[0] = hllcFluxX(ghostLeft(t.faceL[0], t.bc), t.faceL[0])
  for i in 1 ..< N1D:
    t.flux[i] = hllcFluxX(t.faceR[i - 1], t.faceL[i])
  t.flux[N1D] = hllcFluxX(t.faceR[N1D - 1], ghostRight(t.faceR[N1D - 1], t.bc))

  for i in 0 ..< N1D:
    let fl = t.flux[i]
    let fr = t.flux[i + 1]
    t.uNext[i] = ConsState(
      rho: max(t.u[i].rho - dtOverDx * (fr.rho - fl.rho), RHO_FLOOR),
      rhou: t.u[i].rhou - dtOverDx * (fr.rhou - fl.rhou),
      rhov: t.u[i].rhov - dtOverDx * (fr.rhov - fl.rhov),
      energy: max(t.u[i].energy - dtOverDx * (fr.energy - fl.energy), P_FLOOR),
    )

  for i in 0 ..< N1D:
    t.u[i] = t.uNext[i]

  dt

proc initGrid2D*(g: var Grid2D) =
  g.dx = 1.0'f32 / float32(NX2D)
  g.dy = 0.75'f32 / float32(NY2D)

  for j in 0 ..< NY2D:
    let y = (float32(j) + 0.5'f32) * g.dy
    for i in 0 ..< NX2D:
      let x = (float32(i) + 0.5'f32) * g.dx
      let idx = j * NX2D + i

      # High-pressure cylindrical blast centered at (0.30, 0.375) + dense cold bubble at (0.62, 0.375)
      let dxB = x - 0.30'f32
      let dyB = y - 0.375'f32
      let r2B = dxB * dxB + dyB * dyB

      let dxH = x - 0.62'f32
      let dyH = y - 0.375'f32
      let r2H = dxH * dxH + dyH * dyH

      var w = PrimState(rho: 1.0'f32, u: 0.0'f32, v: 0.0'f32, p: 1.0'f32)
      if r2B < 0.0144'f32: # r < 0.12
        w = PrimState(rho: 2.5'f32, u: 0.0'f32, v: 0.0'f32, p: 45.0'f32)
      elif r2H < 0.0196'f32: # r < 0.14 dense cloud
        w = PrimState(rho: 3.4'f32, u: 0.0'f32, v: 0.0'f32, p: 1.0'f32)

      g.w[idx] = w
      g.u[idx] = primToCons(w)

proc sweepX2D(g: var Grid2D, dt: float32) =
  let dtOverDx = dt / g.dx
  let halfDtOverDx = 0.5'f32 * dtOverDx

  for j in 0 ..< NY2D:
    let row = j * NX2D
    for i in 0 ..< NX2D:
      g.w[row + i] = consToPrim(g.u[row + i])

    for i in 0 ..< NX2D:
      let w0 = g.w[row + i]
      let wm = if i == 0: PrimState(rho: w0.rho, u: -w0.u, v: w0.v, p: w0.p) else: g.w[row + i - 1]
      let wp = if i == NX2D - 1: PrimState(rho: w0.rho, u: -w0.u, v: w0.v, p: w0.p) else: g.w[row + i + 1]
      let slope = limitPrimSlope(wm, w0, wp, slVanLeer)
      musclReconstructX(w0, slope, halfDtOverDx, g.faceL[row + i], g.faceR[row + i])

    let fRow = j * (NX2D + 1)
    let wFirst = g.faceL[row]
    g.fluxX[fRow] = hllcFluxX(PrimState(rho: wFirst.rho, u: -wFirst.u, v: wFirst.v, p: wFirst.p), wFirst)
    for i in 1 ..< NX2D:
      g.fluxX[fRow + i] = hllcFluxX(g.faceR[row + i - 1], g.faceL[row + i])
    let wLast = g.faceR[row + NX2D - 1]
    g.fluxX[fRow + NX2D] = hllcFluxX(wLast, PrimState(rho: wLast.rho, u: -wLast.u, v: wLast.v, p: wLast.p))

    for i in 0 ..< NX2D:
      let fl = g.fluxX[fRow + i]
      let fr = g.fluxX[fRow + i + 1]
      let u0 = g.u[row + i]
      g.u[row + i] = ConsState(
        rho: max(u0.rho - dtOverDx * (fr.rho - fl.rho), RHO_FLOOR),
        rhou: u0.rhou - dtOverDx * (fr.rhou - fl.rhou),
        rhov: u0.rhov - dtOverDx * (fr.rhov - fl.rhov),
        energy: max(u0.energy - dtOverDx * (fr.energy - fl.energy), P_FLOOR),
      )

proc sweepY2D(g: var Grid2D, dt: float32) =
  let dtOverDy = dt / g.dy
  let halfDtOverDy = 0.5'f32 * dtOverDy

  for idx in 0 ..< CELLS2D:
    g.w[idx] = consToPrim(g.u[idx])

  for i in 0 ..< NX2D:
    for j in 0 ..< NY2D:
      let idx = j * NX2D + i
      let w0 = g.w[idx]
      let wm = if j == 0: PrimState(rho: w0.rho, u: w0.u, v: -w0.v, p: w0.p) else: g.w[(j - 1) * NX2D + i]
      let wp = if j == NY2D - 1: PrimState(rho: w0.rho, u: w0.u, v: -w0.v, p: w0.p) else: g.w[(j + 1) * NX2D + i]
      let slope = limitPrimSlope(wm, w0, wp, slVanLeer)
      musclReconstructY(w0, slope, halfDtOverDy, g.faceL[idx], g.faceR[idx])

    let wBot = g.faceL[i]
    g.fluxY[i] = hllcFluxY(PrimState(rho: wBot.rho, u: wBot.u, v: -wBot.v, p: wBot.p), wBot)
    for j in 1 ..< NY2D:
      g.fluxY[j * NX2D + i] = hllcFluxY(g.faceR[(j - 1) * NX2D + i], g.faceL[j * NX2D + i])
    let wTop = g.faceR[(NY2D - 1) * NX2D + i]
    g.fluxY[NY2D * NX2D + i] = hllcFluxY(wTop, PrimState(rho: wTop.rho, u: wTop.u, v: -wTop.v, p: wTop.p))

    for j in 0 ..< NY2D:
      let idx = j * NX2D + i
      let fb = g.fluxY[j * NX2D + i]
      let ft = g.fluxY[(j + 1) * NX2D + i]
      let u0 = g.u[idx]
      g.u[idx] = ConsState(
        rho: max(u0.rho - dtOverDy * (ft.rho - fb.rho), RHO_FLOOR),
        rhou: u0.rhou - dtOverDy * (ft.rhou - fb.rhou),
        rhov: u0.rhov - dtOverDy * (ft.rhov - fb.rhov),
        energy: max(u0.energy - dtOverDy * (ft.energy - fb.energy), P_FLOOR),
      )

proc stepGrid2D*(g: var Grid2D, cfl: float32): float32 =
  var maxWave = 1e-4'f32
  for idx in 0 ..< CELLS2D:
    let w = consToPrim(g.u[idx])
    let c = soundSpeed(w)
    let sx = fabsf(w.u) + c
    let sy = fabsf(w.v) + c
    if sx > maxWave: maxWave = sx
    if sy > maxWave: maxWave = sy

  let dt = cfl * min(g.dx, g.dy) / maxWave
  # Strang splitting: X(dt/2) -> Y(dt) -> X(dt/2)
  sweepX2D(g, 0.5'f32 * dt)
  sweepY2D(g, dt)
  sweepX2D(g, 0.5'f32 * dt)
  dt
