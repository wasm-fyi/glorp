{.push checks: off.}

import field

proc minmod(a, b: float32): float32 {.inline.} =
  if a * b <= 0.0'f32: 0.0'f32
  elif fabsf(a) < fabsf(b): a
  else: b

proc advectDiffuseVelocity(g: var ShearGrid) =
  let dt = g.dt
  let invDx = INV_DX
  let inv2dx = 0.5'f32 * INV_DX
  let invDx2 = INV_DX * INV_DX
  let nu = g.nu
  let ri = g.riNumber

  for j in 0 ..< N:
    let jm = (j - 1) and MASK
    let jp = (j + 1) and MASK
    let row = j * N
    let rowM = jm * N
    let rowP = jp * N

    for i in 0 ..< N:
      let im = (i - 1) and MASK
      let ip = (i + 1) and MASK
      let idx = row + i

      let u0 = g.u[idx]
      let v0 = g.v[idx]
      let uL = g.u[row + im]
      let uR = g.u[row + ip]
      let uB = g.u[rowM + i]
      let uT = g.u[rowP + i]

      let vL = g.v[row + im]
      let vR = g.v[row + ip]
      let vB = g.v[rowM + i]
      let vT = g.v[rowP + i]

      # Upwind-biased 2nd-order limited convection + central viscous diffusion
      let dudx = if u0 >= 0.0'f32:
        (u0 - uL) * invDx + 0.5'f32 * minmod(uR - u0, u0 - uL) * invDx * 0.25'f32
      else:
        (uR - u0) * invDx - 0.5'f32 * minmod(uR - u0, u0 - uL) * invDx * 0.25'f32

      let dudy = if v0 >= 0.0'f32: (u0 - uB) * invDx else: (uT - u0) * invDx
      let dvdx = if u0 >= 0.0'f32: (v0 - vL) * invDx else: (vR - v0) * invDx
      let dvdy = if v0 >= 0.0'f32: (v0 - vB) * invDx else: (vT - v0) * invDx

      let lapU = (uL + uR + uB + uT - 4.0'f32 * u0) * invDx2
      let lapV = (vL + vR + vB + vT - 4.0'f32 * v0) * invDx2

      # Boussinesq stratified restoring buoyancy force proportional to Richardson number
      let buoy = -ri * (g.tracer[idx] - 0.5'f32)
      let gradPx = (g.p[row + ip] - g.p[row + im]) * inv2dx
      let gradPy = (g.p[rowP + i] - g.p[rowM + i]) * inv2dx

      g.uStar[idx] = clampF(u0 + dt * (-(u0 * dudx + v0 * dudy) + nu * lapU - 0.25'f32 * gradPx), -4.0'f32, 4.0'f32)
      g.vStar[idx] = clampF(v0 + dt * (-(u0 * dvdx + v0 * dvdy) + nu * lapV + buoy - 0.25'f32 * gradPy), -4.0'f32, 4.0'f32)

proc solvePeriodicPressure(g: var ShearGrid) =
  let inv2dxDt = (0.5'f32 * INV_DX) / g.dt
  let dx2 = DX * DX

  for j in 0 ..< N:
    let jm = (j - 1) and MASK
    let jp = (j + 1) and MASK
    let row = j * N
    let rowM = jm * N
    let rowP = jp * N
    for i in 0 ..< N:
      let im = (i - 1) and MASK
      let ip = (i + 1) and MASK
      let divVal = (g.uStar[row + ip] - g.uStar[row + im] + g.vStar[rowP + i] - g.vStar[rowM + i]) * inv2dxDt
      g.rhs[row + i] = divVal

  # Red-Black Gauss-Seidel SOR sweeps (periodic 64x64)
  let omega = 1.45'f32
  let oneMinusOmega = 1.0'f32 - omega
  for it in 0 ..< 22:
    for color in 0 ..< 2:
      for j in 0 ..< N:
        let jm = (j - 1) and MASK
        let jp = (j + 1) and MASK
        let row = j * N
        let rowM = jm * N
        let rowP = jp * N
        let startI = (j + color) and 1
        var i = startI
        while i < N:
          let im = (i - 1) and MASK
          let ip = (i + 1) and MASK
          let gs = 0.25'f32 * (g.p[row + im] + g.p[row + ip] + g.p[rowM + i] + g.p[rowP + i] - dx2 * g.rhs[row + i])
          g.p[row + i] = oneMinusOmega * g.p[row + i] + omega * gs
          i += 2

  # Remove mean pressure gauge drift
  var pMean = 0.0'f32
  for idx in 0 ..< CELLS:
    pMean += g.p[idx]
  pMean /= float32(CELLS)
  for idx in 0 ..< CELLS:
    g.p[idx] -= pMean

proc projectVelocityAndAdvectTracer(g: var ShearGrid) =
  let dtInv2dx = g.dt * 0.5'f32 * INV_DX

  for j in 0 ..< N:
    let jm = (j - 1) and MASK
    let jp = (j + 1) and MASK
    let row = j * N
    let rowM = jm * N
    let rowP = jp * N
    for i in 0 ..< N:
      let im = (i - 1) and MASK
      let ip = (i + 1) and MASK
      let idx = row + i
      g.u[idx] = g.uStar[idx] - dtInv2dx * (g.p[row + ip] - g.p[row + im])
      g.v[idx] = g.vStar[idx] - dtInv2dx * (g.p[rowP + i] - g.p[rowM + i])

  # Semi-Lagrangian Catmull-Rom / clamped bilinear tracer advection
  let dtInvDx = g.dt * INV_DX
  let nF = float32(N)
  for j in 0 ..< N:
    let row = j * N
    for i in 0 ..< N:
      let idx = row + i
      var px = float32(i) - g.u[idx] * dtInvDx
      var py = float32(j) - g.v[idx] * dtInvDx

      while px < 0.0'f32: px += nF
      while px >= nF: px -= nF
      while py < 0.0'f32: py += nF
      while py >= nF: py -= nF

      let x0 = int(px) and MASK
      let y0 = int(py) and MASK
      let x1 = (x0 + 1) and MASK
      let y1 = (y0 + 1) and MASK
      let tx = px - float32(int(px))
      let ty = py - float32(int(py))

      let t00 = g.tracer[y0 * N + x0]
      let t10 = g.tracer[y0 * N + x1]
      let t01 = g.tracer[y1 * N + x0]
      let t11 = g.tracer[y1 * N + x1]

      let t0 = t00 + tx * (t10 - t00)
      let t1 = t01 + tx * (t11 - t01)
      g.tracerNext[idx] = clampF(t0 + ty * (t1 - t0), 0.0'f32, 1.0'f32)

  for idx in 0 ..< CELLS:
    g.tracer[idx] = g.tracerNext[idx]

proc stepKelvinHelmholtz*(g: var ShearGrid) =
  advectDiffuseVelocity(g)
  solvePeriodicPressure(g)
  projectVelocityAndAdvectTracer(g)
