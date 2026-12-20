## Shallow-Ice Approximation (SIA) with Glen's Flow Law (n=3),
## Weertman basal sliding, and marine floatation calving.

const
  GridN* = 64
  GridCells* = GridN * GridN
  Dx* = 20000.0'f64       # 20 km horizontal resolution
  InvDx* = 1.0'f64 / Dx
  Dt* = 0.25'f64          # 0.25 year timestep
  NumSteps* = 160         # 40 model years

  RhoIce = 910.0'f64
  RhoWater = 1028.0'f64
  Gravity = 9.81'f64
  FloatRatio = RhoWater / RhoIce

  # Glen's flow parameter A (yr^-1 Pa^-3)
  GlenA = 1.0e-16'f64
  RhoG = RhoIce * Gravity
  GammaCreep = 2.0'f64 * GlenA * (RhoG * RhoG * RhoG) / 5.0'f64

  # Weertman basal sliding factor
  SlideC = 1.8e-11'f64
  GammaSlide = SlideC * (RhoG * RhoG)

  # CFL-safe explicit diffusivity cap: D <= 0.14 * Dx^2 / Dt
  MaxDiffusivity = 0.14'f64 * Dx * Dx / Dt

proc cSqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc cSin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cCos(x: float64): float64 {.importc: "cos", header: "<math.h>".}

type
  IceGrid* = object
    bed*: array[GridCells, float64]
    thick*: array[GridCells, float64]
    thickNext*: array[GridCells, float64]
    surf*: array[GridCells, float64]
    qx*: array[GridCells, float64]
    qy*: array[GridCells, float64]
    basalWarm*: array[GridCells, float64]

var simGrid*: IceGrid

proc idx(x, y: int): int {.inline.} =
  y * GridN + x

proc clampF(v, lo, hi: float64): float64 {.inline.} =
  if v < lo: return lo
  if v > hi: return hi
  return v

proc initContinent*(g: var IceGrid) =
  let half = float64(GridN - 1) * 0.5'f64
  for y in 0 ..< GridN:
    let ny = (float64(y) - half) / half
    for x in 0 ..< GridN:
      let nx = (float64(x) - half) / half
      let r2 = nx * nx + ny * ny
      let r = cSqrt(r2)

      # Synthetic continental plateau with central highland dome, fjord valleys, and shelf
      let fjord = 260.0'f64 * cCos(nx * 9.424778'f64) * cSin(ny * 6.283185'f64) * clampF(r, 0.0'f64, 1.0'f64)
      let ridge = 180.0'f64 * cSin(nx * 4.712389'f64 + ny * 3.141593'f64)
      let baseBed = 1150.0'f64 - 1650.0'f64 * r2 + fjord + ridge
      let i = idx(x, y)
      g.bed[i] = baseBed

      # Initial ice cap seeded over highlands
      var h0 = 0.0'f64
      if r < 0.72'f64:
        h0 = 1650.0'f64 * (1.0'f64 - (r / 0.72'f64) * (r / 0.72'f64))
        if baseBed < 0.0'f64 and h0 < (-baseBed * FloatRatio):
          h0 = 0.0'f64
      g.thick[i] = h0
      g.thickNext[i] = h0
      g.surf[i] = baseBed + h0
      g.qx[i] = 0.0'f64
      g.qy[i] = 0.0'f64
      # Basal sliding factor higher on low-lying sedimentary troughs & marine margins
      g.basalWarm[i] = clampF(1.0'f64 - (baseBed - 100.0'f64) / 900.0'f64, 0.15'f64, 1.0'f64)

proc stepIceSheet*(g: var IceGrid, step: int) =
  let t = float64(step) * Dt
  # Climate forcing: Equilibrium Line Altitude oscillates over 40-yr cycle
  let ela = 820.0'f64 + 260.0'f64 * cSin(2.0'f64 * 3.141592653589793'f64 * t / 40.0'f64)

  for i in 0 ..< GridCells:
    g.surf[i] = g.bed[i] + g.thick[i]
    g.qx[i] = 0.0'f64
    g.qy[i] = 0.0'f64

  # Compute staggered x-fluxes on (x + 1/2, y)
  for y in 1 ..< GridN - 1:
    for x in 0 ..< GridN - 1:
      let i0 = idx(x, y)
      let i1 = i0 + 1
      let hMid = 0.5'f64 * (g.thick[i0] + g.thick[i1])
      if hMid <= 1.0e-3'f64:
        continue

      let dSdx = (g.surf[i1] - g.surf[i0]) * InvDx
      let dSdy = 0.25'f64 * (
        g.surf[idx(x, y + 1)] - g.surf[idx(x, y - 1)] +
        g.surf[idx(x + 1, y + 1)] - g.surf[idx(x + 1, y - 1)]
      ) * InvDx
      let grad2 = dSdx * dSdx + dSdy * dSdy
      let grad = cSqrt(grad2)

      let h3 = hMid * hMid * hMid
      let h5 = h3 * hMid * hMid
      let dCreep = GammaCreep * h5 * grad2
      let warm = 0.5'f64 * (g.basalWarm[i0] + g.basalWarm[i1])
      let dSlide = if hMid > 80.0'f64: warm * GammaSlide * h3 * grad else: 0.0'f64
      let diff = clampF(dCreep + dSlide, 0.0'f64, MaxDiffusivity)
      g.qx[i0] = -diff * dSdx

  # Compute staggered y-fluxes on (x, y + 1/2)
  for y in 0 ..< GridN - 1:
    for x in 1 ..< GridN - 1:
      let i0 = idx(x, y)
      let i1 = idx(x, y + 1)
      let hMid = 0.5'f64 * (g.thick[i0] + g.thick[i1])
      if hMid <= 1.0e-3'f64:
        continue

      let dSdy = (g.surf[i1] - g.surf[i0]) * InvDx
      let dSdx = 0.25'f64 * (
        g.surf[idx(x + 1, y)] - g.surf[idx(x - 1, y)] +
        g.surf[idx(x + 1, y + 1)] - g.surf[idx(x - 1, y + 1)]
      ) * InvDx
      let grad2 = dSdx * dSdx + dSdy * dSdy
      let grad = cSqrt(grad2)

      let h3 = hMid * hMid * hMid
      let h5 = h3 * hMid * hMid
      let dCreep = GammaCreep * h5 * grad2
      let warm = 0.5'f64 * (g.basalWarm[i0] + g.basalWarm[i1])
      let dSlide = if hMid > 80.0'f64: warm * GammaSlide * h3 * grad else: 0.0'f64
      let diff = clampF(dCreep + dSlide, 0.0'f64, MaxDiffusivity)
      g.qy[i0] = -diff * dSdy

  # Advance ice thickness via flux divergence, climate SMB, and calving margin rule
  for y in 1 ..< GridN - 1:
    for x in 1 ..< GridN - 1:
      let i = idx(x, y)
      let divQ = ((g.qx[i] - g.qx[i - 1]) + (g.qy[i] - g.qy[idx(x, y - 1)])) * InvDx
      let smb = clampF(0.0014'f64 * (g.surf[i] - ela), -3.5'f64, 0.9'f64)
      var hNew = g.thick[i] + Dt * (smb - divQ)
      if hNew < 0.0'f64:
        hNew = 0.0'f64

      # Marine floatation calving criterion where bedrock is below sea level
      let b = g.bed[i]
      if b < 0.0'f64:
        let hFloat = -b * FloatRatio
        if hNew > 0.0'f64 and hNew < hFloat:
          # Calve marine floating tongue progressively
          hNew *= 0.35'f64
          if hNew < 5.0'f64:
            hNew = 0.0'f64

      g.thickNext[i] = hNew

  # Zero Dirichlet ice thickness at outer ocean boundary
  for x in 0 ..< GridN:
    g.thickNext[idx(x, 0)] = 0.0'f64
    g.thickNext[idx(x, GridN - 1)] = 0.0'f64
  for y in 0 ..< GridN:
    g.thickNext[idx(0, y)] = 0.0'f64
    g.thickNext[idx(GridN - 1, y)] = 0.0'f64

  for i in 0 ..< GridCells:
    g.thick[i] = g.thickNext[i]
    g.surf[i] = g.bed[i] + g.thick[i]
