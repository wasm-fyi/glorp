import std/math
import levelset_shapes
import weno5

proc wenoEikonalBandRms*(
  phi: ptr float64,
  stride, nx, ny: cint,
  dx, bandWidth: float64
): float64 {.importc: "weno_eikonal_band_rms", cdecl.}

type
  ReinitResult* = object
    eikonalBefore*: float64
    eikonalAfter*: float64
    areaBefore*: float64
    areaAfter*: float64
    minAfter*: float64
    maxAfter*: float64
    finalGrid*: LevelSetGrid

proc computeArea(g: LevelSetGrid): float64 =
  let eps = 1.5 * g.dx
  let cellArea = g.dx * g.dx
  var total = 0.0
  for iy in 0 ..< g.ny:
    let base = (iy + g.pad) * g.stride + g.pad
    for ix in 0 ..< g.nx:
      let p = g.phi[base + ix]
      let h = if p < -eps: 1.0
              elif p > eps: 0.0
              else: 0.5 * (1.0 - p / eps - sin(3.141592653589793 * p / eps) / 3.141592653589793)
      total += h * cellArea
  total

proc reinitializeWeno5Rk3*(nx, ny: int, kind: ShapeKind, nSteps: int): ReinitResult =
  var g0 = buildDistortedField(nx, ny, kind)
  var g = g0
  var g1 = g0
  var g2 = g0
  var ws = initWorkspace(g, g0)

  let n = nx * ny
  var rhs = newSeq[float64](n)
  let dtau = 0.35 * g.dx
  let band = 4.5 * g.dx

  let eikBefore = wenoEikonalBandRms(addr g.phi[0], cint(g.stride), cint(nx), cint(ny), g.dx, band)
  let areaBefore = computeArea(g)

  for _ in 0 ..< nSteps:
    # Stage 1: phi1 = phi_n + dtau * L(phi_n)
    computeRhs(g, ws, rhs)
    for iy in 0 ..< ny:
      let rowG = (iy + g.pad) * g.stride + g.pad
      let rowR = iy * nx
      for ix in 0 ..< nx:
        g1.phi[rowG + ix] = g.phi[rowG + ix] + dtau * rhs[rowR + ix]
    extrapolateGhosts(g1)

    # Stage 2: phi2 = 0.75 * phi_n + 0.25 * (phi1 + dtau * L(phi1))
    computeRhs(g1, ws, rhs)
    for iy in 0 ..< ny:
      let rowG = (iy + g.pad) * g.stride + g.pad
      let rowR = iy * nx
      for ix in 0 ..< nx:
        g2.phi[rowG + ix] = 0.75 * g.phi[rowG + ix] + 0.25 * (g1.phi[rowG + ix] + dtau * rhs[rowR + ix])
    extrapolateGhosts(g2)

    # Stage 3: phi_{n+1} = (1/3) * phi_n + (2/3) * (phi2 + dtau * L(phi2))
    computeRhs(g2, ws, rhs)
    for iy in 0 ..< ny:
      let rowG = (iy + g.pad) * g.stride + g.pad
      let rowR = iy * nx
      for ix in 0 ..< nx:
        g.phi[rowG + ix] = (1.0 / 3.0) * g.phi[rowG + ix] + (2.0 / 3.0) * (g2.phi[rowG + ix] + dtau * rhs[rowR + ix])
    extrapolateGhosts(g)

  let eikAfter = wenoEikonalBandRms(addr g.phi[0], cint(g.stride), cint(nx), cint(ny), g.dx, band)
  let areaAfter = computeArea(g)
  var minV = 1e30
  var maxV = -1e30
  for iy in 0 ..< ny:
    let rowG = (iy + g.pad) * g.stride + g.pad
    for ix in 0 ..< nx:
      let v = g.phi[rowG + ix]
      if v < minV: minV = v
      if v > maxV: maxV = v

  ReinitResult(
    eikonalBefore: eikBefore,
    eikonalAfter: eikAfter,
    areaBefore: areaBefore,
    areaAfter: areaAfter,
    minAfter: minV,
    maxAfter: maxV,
    finalGrid: move(g),
  )
