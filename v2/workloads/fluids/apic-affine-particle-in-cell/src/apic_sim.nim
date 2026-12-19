import math3d
import mac_grid

proc simd_bspline_base_idx*(
  qx, qy, qz: float32,
  max_i, max_j, max_k: int32,
  out_ijk: ptr int32
) {.importc, header: "apic_simd.h".}

proc simd_affine_vel*(
  vp: float32,
  c_row4: ptr float32,
  dx, dy, dz: float32
): float32 {.importc, header: "apic_simd.h".}

proc simd_accum_c_row*(
  c_row4: ptr float32,
  scale_w_v: float32,
  dx, dy, dz: float32
) {.importc, header: "apic_simd.h".}

const MaxParticles* = 2400

type
  Particle* = object
    px*, py*, pz*: float32
    vx*, vy*, vz*: float32
    # 3 rows of the 3x3 affine velocity matrix C_p (padded to 4 floats for SIMD128)
    cx*: array[4, float32]
    cy*: array[4, float32]
    cz*: array[4, float32]

  ApicWorld* = object
    grid*: MacGrid
    particles*: array[MaxParticles, Particle]
    numParticles*: int

proc clearMatrixC(p: var Particle) {.inline.} =
  for i in 0..<4:
    p.cx[i] = 0.0'f32
    p.cy[i] = 0.0'f32
    p.cz[i] = 0.0'f32

proc initVortexTest*(w: var ApicWorld) =
  # Seed a rigid-body rotating fluid sphere away from solid walls to verify
  # exact APIC angular momentum preservation across P2G -> G2P!
  initSolids(w.grid)
  var count = 0
  const
    Cx = 0.5'f32
    Cy = 0.5'f32
    Cz = 0.5'f32
    Omega = 3.2'f32 # angular velocity around Z axis
  for gx in 6..13:
    for gy in 6..13:
      for gz in 7..12:
        for sub in 0..1:
          if count >= MaxParticles: break
          let x = (float32(gx) + 0.25'f32 + 0.5'f32 * float32(sub)) * DX
          let y = (float32(gy) + 0.5'f32) * DX
          let z = (float32(gz) + 0.5'f32) * DX
          let rx = x - Cx
          let ry = y - Cy
          if rx * rx + ry * ry + (z - Cz) * (z - Cz) <= 0.16'f32 * 0.16'f32:
            var p: Particle
            p.px = x; p.py = y; p.pz = z
            # Rigid rotation velocity v = omega x r = (-Omega * ry, Omega * rx, 0)
            p.vx = -Omega * ry
            p.vy = Omega * rx
            p.vz = 0.0'f32
            clearMatrixC(p)
            # Exact affine matrix C for rigid rotation around Z: [0, -Omega, 0; Omega, 0, 0; 0, 0, 0]
            p.cx[1] = -Omega
            p.cy[0] = Omega
            w.particles[count] = p
            inc count
  w.numParticles = count

proc initDamBreak*(w: var ApicWorld) =
  # 3D dam-break column on left side [1..8] x [1..14] x [1..18] (inside solid walls)
  initSolids(w.grid)
  var count = 0
  for i in 1..8:
    for j in 1..14:
      for k in 2..17:
        if count >= MaxParticles: break
        var p: Particle
        # Deterministic stratified sub-cell jitter
        let jitter = float32(((i * 73 + j * 37 + k * 19) and 7)) * (0.04'f32 * DX)
        p.px = (float32(i) + 0.35'f32) * DX + jitter
        p.py = (float32(j) + 0.40'f32) * DX
        p.pz = (float32(k) + 0.45'f32) * DX
        p.vx = 0.15'f32 * float32(sinD(float64(k) * 0.5))
        p.vy = 0.0'f32
        p.vz = 0.0'f32
        clearMatrixC(p)
        w.particles[count] = p
        inc count
  w.numParticles = count

proc computeTotalAngularMomentumZ*(w: var ApicWorld): float64 =
  # Jiang et al. (2015) Theorem 1 exact APIC angular momentum invariant (Z-component):
  # L_z = sum_p m_p * (x_p * vy_p - y_p * vx_p + (1/4) * dx^2 * (C_yx - C_xy))
  const Inertia = 0.25 * float64(DX) * float64(DX)
  var lz = 0.0'f64
  for idx in 0..<w.numParticles:
    let p = addr w.particles[idx]
    let orbital = float64(p.px) * float64(p.vy) - float64(p.py) * float64(p.vx)
    let spin = Inertia * (float64(p.cy[0]) - float64(p.cx[1]))
    lz += orbital + spin
  return lz

proc p2g*(w: var ApicWorld, markFluidCells: bool) =
  clearVelocities(w.grid)
  if markFluidCells:
    initSolids(w.grid)

  var wx, wy, wz: array[3, float32]
  var ijk: array[3, int32]

  for idx in 0..<w.numParticles:
    let p = addr w.particles[idx]

    if markFluidCells:
      let ci = clamp(int(p.px * INV_DX), 1, NX - 2)
      let cj = clamp(int(p.py * INV_DX), 1, NY - 2)
      let ck = clamp(int(p.pz * INV_DX), 1, NZ - 2)
      let c = cIdx(ci, cj, ck)
      if w.grid.cellType[c] == CellAir:
        w.grid.cellType[c] = CellFluid

    let gxP = p.px * INV_DX
    let gyP = p.py * INV_DX
    let gzP = p.pz * INV_DX

    # 1. U-faces: staggered at (i*dx, (j+0.5)*dx, (k+0.5)*dx)
    simd_bspline_base_idx(gxP, gyP - 0.5'f32, gzP - 0.5'f32, int32(NX - 2), int32(NY - 3), int32(NZ - 3), addr ijk[0])
    let bu = int(ijk[0]); let bju = int(ijk[1]); let bku = int(ijk[2])
    quadraticWeights(gxP - float32(bu), wx)
    quadraticWeights(gyP - 0.5'f32 - float32(bju), wy)
    quadraticWeights(gzP - 0.5'f32 - float32(bku), wz)

    for di in 0..2:
      let gi = bu + di
      let gx = float32(gi) * DX
      let dx = gx - p.px
      for dj in 0..2:
        let gj = bju + dj
        let gy = (float32(gj) + 0.5'f32) * DX
        let dy = gy - p.py
        let wxy = wx[di] * wy[dj]
        for dk in 0..2:
          let gk = bku + dk
          let gz = (float32(gk) + 0.5'f32) * DX
          let weight = wxy * wz[dk]
          let vAff = simd_affine_vel(p.vx, addr p.cx[0], dx, dy, gz - p.pz)
          let fIdx = uIdx(gi, gj, gk)
          w.grid.mu[fIdx] += weight
          w.grid.u[fIdx] += weight * vAff

    # 2. V-faces: staggered at ((i+0.5)*dx, j*dx, (k+0.5)*dx)
    simd_bspline_base_idx(gxP - 0.5'f32, gyP, gzP - 0.5'f32, int32(NX - 3), int32(NY - 2), int32(NZ - 3), addr ijk[0])
    let biv = int(ijk[0]); let bv = int(ijk[1]); let bkv = int(ijk[2])
    quadraticWeights(gxP - 0.5'f32 - float32(biv), wx)
    quadraticWeights(gyP - float32(bv), wy)
    quadraticWeights(gzP - 0.5'f32 - float32(bkv), wz)

    for di in 0..2:
      let gi = biv + di
      let gx = (float32(gi) + 0.5'f32) * DX
      let dx = gx - p.px
      for dj in 0..2:
        let gj = bv + dj
        let gy = float32(gj) * DX
        let dy = gy - p.py
        let wxy = wx[di] * wy[dj]
        for dk in 0..2:
          let gk = bkv + dk
          let gz = (float32(gk) + 0.5'f32) * DX
          let weight = wxy * wz[dk]
          let vAff = simd_affine_vel(p.vy, addr p.cy[0], dx, dy, gz - p.pz)
          let fIdx = vIdx(gi, gj, gk)
          w.grid.mv[fIdx] += weight
          w.grid.v[fIdx] += weight * vAff

    # 3. W-faces: staggered at ((i+0.5)*dx, (j+0.5)*dx, k*dx)
    simd_bspline_base_idx(gxP - 0.5'f32, gyP - 0.5'f32, gzP, int32(NX - 3), int32(NY - 3), int32(NZ - 2), addr ijk[0])
    let biw = int(ijk[0]); let bjw = int(ijk[1]); let bw = int(ijk[2])
    quadraticWeights(gxP - 0.5'f32 - float32(biw), wx)
    quadraticWeights(gyP - 0.5'f32 - float32(bjw), wy)
    quadraticWeights(gzP - float32(bw), wz)

    for di in 0..2:
      let gi = biw + di
      let gx = (float32(gi) + 0.5'f32) * DX
      let dx = gx - p.px
      for dj in 0..2:
        let gj = bjw + dj
        let gy = (float32(gj) + 0.5'f32) * DX
        let dy = gy - p.py
        let wxy = wx[di] * wy[dj]
        for dk in 0..2:
          let gk = bw + dk
          let gz = float32(gk) * DX
          let weight = wxy * wz[dk]
          let vAff = simd_affine_vel(p.vz, addr p.cz[0], dx, dy, gz - p.pz)
          let fIdx = wIdx(gi, gj, gk)
          w.grid.mw[fIdx] += weight
          w.grid.w[fIdx] += weight * vAff

  normalizeVelocities(w.grid)

proc g2p*(w: var ApicWorld) =
  const InvInertia = 4.0'f32 * INV_DX * INV_DX # D^{-1} = 4 / dx^2 for quadratic B-splines
  var wx, wy, wz: array[3, float32]
  var ijk: array[3, int32]

  for idx in 0..<w.numParticles:
    let p = addr w.particles[idx]
    p.vx = 0.0'f32
    p.vy = 0.0'f32
    p.vz = 0.0'f32
    clearMatrixC(p[])

    let gxP = p.px * INV_DX
    let gyP = p.py * INV_DX
    let gzP = p.pz * INV_DX

    # 1. Gather U + cx row
    simd_bspline_base_idx(gxP, gyP - 0.5'f32, gzP - 0.5'f32, int32(NX - 2), int32(NY - 3), int32(NZ - 3), addr ijk[0])
    let bu = int(ijk[0]); let bju = int(ijk[1]); let bku = int(ijk[2])
    quadraticWeights(gxP - float32(bu), wx)
    quadraticWeights(gyP - 0.5'f32 - float32(bju), wy)
    quadraticWeights(gzP - 0.5'f32 - float32(bku), wz)

    for di in 0..2:
      let gi = bu + di
      let dx = float32(gi) * DX - p.px
      for dj in 0..2:
        let gj = bju + dj
        let dy = (float32(gj) + 0.5'f32) * DX - p.py
        let wxy = wx[di] * wy[dj]
        for dk in 0..2:
          let gk = bku + dk
          let gz = (float32(gk) + 0.5'f32) * DX
          let weight = wxy * wz[dk]
          let vel = w.grid.u[uIdx(gi, gj, gk)]
          p.vx += weight * vel
          simd_accum_c_row(addr p.cx[0], InvInertia * weight * vel, dx, dy, gz - p.pz)

    # 2. Gather V + cy row
    simd_bspline_base_idx(gxP - 0.5'f32, gyP, gzP - 0.5'f32, int32(NX - 3), int32(NY - 2), int32(NZ - 3), addr ijk[0])
    let biv = int(ijk[0]); let bv = int(ijk[1]); let bkv = int(ijk[2])
    quadraticWeights(gxP - 0.5'f32 - float32(biv), wx)
    quadraticWeights(gyP - float32(bv), wy)
    quadraticWeights(gzP - 0.5'f32 - float32(bkv), wz)

    for di in 0..2:
      let gi = biv + di
      let dx = (float32(gi) + 0.5'f32) * DX - p.px
      for dj in 0..2:
        let gj = bv + dj
        let dy = float32(gj) * DX - p.py
        let wxy = wx[di] * wy[dj]
        for dk in 0..2:
          let gk = bkv + dk
          let gz = (float32(gk) + 0.5'f32) * DX
          let weight = wxy * wz[dk]
          let vel = w.grid.v[vIdx(gi, gj, gk)]
          p.vy += weight * vel
          simd_accum_c_row(addr p.cy[0], InvInertia * weight * vel, dx, dy, gz - p.pz)

    # 3. Gather W + cz row
    simd_bspline_base_idx(gxP - 0.5'f32, gyP - 0.5'f32, gzP, int32(NX - 3), int32(NY - 3), int32(NZ - 2), addr ijk[0])
    let biw = int(ijk[0]); let bjw = int(ijk[1]); let bw = int(ijk[2])
    quadraticWeights(gxP - 0.5'f32 - float32(biw), wx)
    quadraticWeights(gyP - 0.5'f32 - float32(bjw), wy)
    quadraticWeights(gzP - float32(bw), wz)

    for di in 0..2:
      let gi = biw + di
      let dx = (float32(gi) + 0.5'f32) * DX - p.px
      for dj in 0..2:
        let gj = bjw + dj
        let dy = (float32(gj) + 0.5'f32) * DX - p.py
        let wxy = wx[di] * wy[dj]
        for dk in 0..2:
          let gk = bw + dk
          let gz = float32(gk) * DX
          let weight = wxy * wz[dk]
          let vel = w.grid.w[wIdx(gi, gj, gk)]
          p.vz += weight * vel
          simd_accum_c_row(addr p.cz[0], InvInertia * weight * vel, dx, dy, gz - p.pz)

proc advectParticles*(w: var ApicWorld, dt: float32) =
  const
    Lo = 1.01'f32 * DX
    Hi = float32(NX - 1) * DX - 0.01'f32 * DX
    WeirX0 = 10.0'f32 * DX
    WeirX1 = 12.0'f32 * DX
    WeirY1 = 6.0'f32 * DX
    WeirZ0 = 6.0'f32 * DX
    WeirZ1 = 14.0'f32 * DX

  for idx in 0..<w.numParticles:
    let p = addr w.particles[idx]
    p.px += dt * p.vx
    p.py += dt * p.vy
    p.pz += dt * p.vz

    if p.px < Lo:
      p.px = Lo
      if p.vx < 0.0'f32: p.vx = 0.0'f32
    elif p.px > Hi:
      p.px = Hi
      if p.vx > 0.0'f32: p.vx = 0.0'f32

    if p.py < Lo:
      p.py = Lo
      if p.vy < 0.0'f32: p.vy = 0.0'f32
    elif p.py > Hi:
      p.py = Hi
      if p.vy > 0.0'f32: p.vy = 0.0'f32

    if p.pz < Lo:
      p.pz = Lo
      if p.vz < 0.0'f32: p.vz = 0.0'f32
    elif p.pz > Hi:
      p.pz = Hi
      if p.vz > 0.0'f32: p.vz = 0.0'f32

    # Push particles out of the interior solid weir obstacle
    if p.px > WeirX0 and p.px < WeirX1 and p.py < WeirY1 and p.pz > WeirZ0 and p.pz < WeirZ1:
      let dLeft = p.px - WeirX0
      let dRight = WeirX1 - p.px
      let dTop = WeirY1 - p.py
      if dTop <= dLeft and dTop <= dRight:
        p.py = WeirY1
        if p.vy < 0.0'f32: p.vy = 0.0'f32
      elif dLeft <= dRight:
        p.px = WeirX0
        if p.vx > 0.0'f32: p.vx = 0.0'f32
      else:
        p.px = WeirX1
        if p.vx < 0.0'f32: p.vx = 0.0'f32
