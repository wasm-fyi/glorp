## Macklin-Muller (2013) Position Based Fluids (PBF) 2D SPH Solver
## with uniform spatial hash grid, iterative density constraints,
## tensile instability artificial pressure (s_corr), and XSPH viscosity.

const
  Cols = 20
  Rows = 32
  NumParticles* = Cols * Rows # 640 particles
  NumSteps* = 75
  SolverIters = 4

  Pi = 3.141592653589793'f64
  H = 0.08'f64
  H2 = H * H
  H5 = H2 * H2 * H
  H8 = H5 * H2 * H
  Poly6Coeff = 4.0'f64 / (Pi * H8)
  SpikyGradCoeff = -30.0'f64 / (Pi * H5)

  Spacing = 0.036'f64
  ParticleMass = Spacing * Spacing
  Rho0 = 1.0'f64
  MassOverRho0 = ParticleMass / Rho0
  InvRho0 = 1.0'f64 / Rho0

  DomainW = 2.40'f64
  DomainH = 1.60'f64
  WallPad = 0.02'f64

  GridW = 32
  GridH = 22
  GridCells = GridW * GridH

  Dt = 0.012'f64
  InvDt = 1.0'f64 / Dt
  GravityY = -9.81'f64
  CfmEps = 250.0'f64
  ScorrK = 0.0008'f64
  XsPhC = 0.035'f64

  # Reference Poly6(0.2*H, H) for tensile instability correction
  RefR = 0.2'f64 * H
  RefDiff = H2 - RefR * RefR
  WRefInv = 1.0'f64 / (Poly6Coeff * RefDiff * RefDiff * RefDiff)

proc cSqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}

type
  PbfSystem* = object
    x*: array[NumParticles, float64]
    y*: array[NumParticles, float64]
    px*: array[NumParticles, float64]
    py*: array[NumParticles, float64]
    vx*: array[NumParticles, float64]
    vy*: array[NumParticles, float64]
    lambda*: array[NumParticles, float64]
    dpx*: array[NumParticles, float64]
    dpy*: array[NumParticles, float64]
    xsphX*: array[NumParticles, float64]
    xsphY*: array[NumParticles, float64]
    head*: array[GridCells, int32]
    next*: array[NumParticles, int32]

var sys*: PbfSystem

proc poly6(r2: float64): float64 {.inline.} =
  if r2 >= H2:
    return 0.0'f64
  let d = H2 - r2
  return Poly6Coeff * d * d * d

proc clampF(v, lo, hi: float64): float64 {.inline.} =
  if v < lo: return lo
  if v > hi: return hi
  return v

proc clampPos(x, y: var float64) {.inline.} =
  x = clampF(x, WallPad, DomainW - WallPad)
  y = clampF(y, WallPad, DomainH - WallPad)

proc initDamBreak*(s: var PbfSystem) =
  var idx = 0
  for r in 0 ..< Rows:
    for c in 0 ..< Cols:
      # Slight deterministic jitter prevents artificial crystal locking
      let jitter = if (r and 1) == 0: 0.001'f64 else: -0.001'f64
      let px = WallPad + 0.04'f64 + float64(c) * Spacing + jitter
      let py = WallPad + 0.04'f64 + float64(r) * Spacing
      s.x[idx] = px
      s.y[idx] = py
      s.px[idx] = px
      s.py[idx] = py
      s.vx[idx] = 0.0'f64
      s.vy[idx] = 0.0'f64
      s.lambda[idx] = 0.0'f64
      s.dpx[idx] = 0.0'f64
      s.dpy[idx] = 0.0'f64
      s.next[idx] = -1'i32
      idx += 1

proc cellCoord(v: float64, limit: int): int {.inline.} =
  var c = int(v / H)
  if c < 0: c = 0
  elif c >= limit: c = limit - 1
  return c

proc buildSpatialHash(s: var PbfSystem) =
  for c in 0 ..< GridCells:
    s.head[c] = -1'i32
  for i in 0 ..< NumParticles:
    let cx = cellCoord(s.px[i], GridW)
    let cy = cellCoord(s.py[i], GridH)
    let cell = cy * GridW + cx
    s.next[i] = s.head[cell]
    s.head[cell] = int32(i)

proc stepPbf*(s: var PbfSystem, stepIdx: int) =
  # 1. Predict positions under gravity + gentle wave-tank forcing
  let waveAx = if stepIdx < 16: 1.6'f64 else: 0.0'f64
  for i in 0 ..< NumParticles:
    s.vx[i] += waveAx * Dt
    s.vy[i] += GravityY * Dt
    var nx = s.x[i] + s.vx[i] * Dt
    var ny = s.y[i] + s.vy[i] * Dt
    clampPos(nx, ny)
    s.px[i] = nx
    s.py[i] = ny

  # 2. Build spatial hash grid for predicted positions
  buildSpatialHash(s)

  # 3. Iterative density constraint solver
  for iter in 0 ..< SolverIters:
    # 3a. Compute Lagrange multipliers lambda_i
    for i in 0 ..< NumParticles:
      let xi = s.px[i]
      let yi = s.py[i]
      let cx = cellCoord(xi, GridW)
      let cy = cellCoord(yi, GridH)

      var rho = 0.0'f64
      var gradIx = 0.0'f64
      var gradIy = 0.0'f64
      var sumGrad2 = 0.0'f64

      let yLo = max(0, cy - 1)
      let yHi = min(GridH - 1, cy + 1)
      let xLo = max(0, cx - 1)
      let xHi = min(GridW - 1, cx + 1)

      for ny in yLo .. yHi:
        let rowOff = ny * GridW
        for nx in xLo .. xHi:
          var j = s.head[rowOff + nx]
          while j >= 0'i32:
            let dx = xi - s.px[j]
            let dy = yi - s.py[j]
            let r2 = dx * dx + dy * dy
            if r2 < H2:
              rho += ParticleMass * poly6(r2)
              if j != int32(i) and r2 > 1.0e-14'f64:
                let r = cSqrt(r2)
                let diff = H - r
                let scale = MassOverRho0 * (SpikyGradCoeff * diff * diff / r)
                let gx = scale * dx
                let gy = scale * dy
                gradIx += gx
                gradIy += gy
                sumGrad2 += gx * gx + gy * gy
            j = s.next[j]

      sumGrad2 += gradIx * gradIx + gradIy * gradIy
      let c = rho * InvRho0 - 1.0'f64
      s.lambda[i] = if c > 0.0'f64: -c / (sumGrad2 + CfmEps) else: 0.0'f64

    # 3b. Compute position deltas with tensile instability correction s_corr
    for i in 0 ..< NumParticles:
      let xi = s.px[i]
      let yi = s.py[i]
      let lamI = s.lambda[i]
      let cx = cellCoord(xi, GridW)
      let cy = cellCoord(yi, GridH)

      var corrX = 0.0'f64
      var corrY = 0.0'f64

      let yLo = max(0, cy - 1)
      let yHi = min(GridH - 1, cy + 1)
      let xLo = max(0, cx - 1)
      let xHi = min(GridW - 1, cx + 1)

      for ny in yLo .. yHi:
        let rowOff = ny * GridW
        for nx in xLo .. xHi:
          var j = s.head[rowOff + nx]
          while j >= 0'i32:
            if j != int32(i):
              let dx = xi - s.px[j]
              let dy = yi - s.py[j]
              let r2 = dx * dx + dy * dy
              if r2 < H2 and r2 > 1.0e-14'f64:
                let r = cSqrt(r2)
                let wRatio = poly6(r2) * WRefInv
                let wRatio2 = wRatio * wRatio
                let sCorr = -ScorrK * (wRatio2 * wRatio2)
                let diff = H - r
                let gradScale = SpikyGradCoeff * diff * diff / r
                let mag = (lamI + s.lambda[j] + sCorr) * gradScale
                corrX += mag * dx
                corrY += mag * dy
            j = s.next[j]

      s.dpx[i] = MassOverRho0 * corrX
      s.dpy[i] = MassOverRho0 * corrY

    # 3c. Apply position updates and wall collision
    for i in 0 ..< NumParticles:
      var nx = s.px[i] + s.dpx[i]
      var ny = s.py[i] + s.dpy[i]
      clampPos(nx, ny)
      s.px[i] = nx
      s.py[i] = ny

  # 4. Derive velocities and apply XSPH viscosity
  for i in 0 ..< NumParticles:
    var vx = (s.px[i] - s.x[i]) * InvDt
    var vy = (s.py[i] - s.y[i]) * InvDt
    # Boundary friction damping on bottom/side walls
    if s.py[i] <= WallPad + 1.0e-5'f64:
      vx *= 0.96'f64
      if vy < 0.0'f64: vy = 0.0'f64
    s.vx[i] = vx
    s.vy[i] = vy

  for i in 0 ..< NumParticles:
    let xi = s.px[i]
    let yi = s.py[i]
    let vxi = s.vx[i]
    let vyi = s.vy[i]
    let cx = cellCoord(xi, GridW)
    let cy = cellCoord(yi, GridH)

    var dvx = 0.0'f64
    var dvy = 0.0'f64

    let yLo = max(0, cy - 1)
    let yHi = min(GridH - 1, cy + 1)
    let xLo = max(0, cx - 1)
    let xHi = min(GridW - 1, cx + 1)

    for ny in yLo .. yHi:
      let rowOff = ny * GridW
      for nx in xLo .. xHi:
        var j = s.head[rowOff + nx]
        while j >= 0'i32:
          if j != int32(i):
            let dx = xi - s.px[j]
            let dy = yi - s.py[j]
            let r2 = dx * dx + dy * dy
            if r2 < H2:
              let w = poly6(r2) * MassOverRho0
              dvx += (s.vx[j] - vxi) * w
              dvy += (s.vy[j] - vyi) * w
          j = s.next[j]

    s.xsphX[i] = vxi + XsPhC * dvx
    s.xsphY[i] = vyi + XsPhC * dvy

  for i in 0 ..< NumParticles:
    s.vx[i] = s.xsphX[i]
    s.vy[i] = s.xsphY[i]
    s.x[i] = s.px[i]
    s.y[i] = s.py[i]
