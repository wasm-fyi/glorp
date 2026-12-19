{.push checks: off.}
import lattice

proc ms_simd_init_forces(
  count: int32,
  gx, gy, gz: float32,
  mass: ptr float32,
  fx, fy, fz: ptr float32
) {.importc, cdecl.}

proc ms_simd_eval_springs(
  num_springs: int32,
  idx_a, idx_b: ptr int32,
  rest_len, stiffness, damping: ptr float32,
  px, py, pz: ptr float32,
  vx, vy, vz: ptr float32,
  fx, fy, fz: ptr float32
) {.importc, cdecl.}

proc ms_simd_rk4_stage_prep(
  count: int32,
  scale: float32,
  inv_mass: ptr float32,
  p0x, p0y, p0z: ptr float32,
  v0x, v0y, v0z: ptr float32,
  kp_x, kp_y, kp_z: ptr float32,
  kv_x, kv_y, kv_z: ptr float32,
  p_out_x, p_out_y, p_out_z: ptr float32,
  v_out_x, v_out_y, v_out_z: ptr float32
) {.importc, cdecl.}

proc ms_simd_rk4_combine(
  count: int32,
  dt_sixth: float32,
  inv_mass: ptr float32,
  px, py, pz: ptr float32,
  vx, vy, vz: ptr float32,
  k1p_x, k1p_y, k1p_z: ptr float32,
  k2p_x, k2p_y, k2p_z: ptr float32,
  k3p_x, k3p_y, k3p_z: ptr float32,
  k4p_x, k4p_y, k4p_z: ptr float32,
  k1v_x, k1v_y, k1v_z: ptr float32,
  k2v_x, k2v_y, k2v_z: ptr float32,
  k3v_x, k3v_y, k3v_z: ptr float32,
  k4v_x, k4v_y, k4v_z: ptr float32
) {.importc, cdecl.}

proc ms_simd_quantize_hash*(
  count: int32,
  px, py, pz: ptr float32,
  seed: uint64
): uint64 {.importc, cdecl.}

type
  Rk4Scratch* = object
    tx* {.align(16).}: array[MAX_NODES, float32]
    ty* {.align(16).}: array[MAX_NODES, float32]
    tz* {.align(16).}: array[MAX_NODES, float32]
    tvx* {.align(16).}: array[MAX_NODES, float32]
    tvy* {.align(16).}: array[MAX_NODES, float32]
    tvz* {.align(16).}: array[MAX_NODES, float32]

    k1px* {.align(16).}: array[MAX_NODES, float32]
    k1py* {.align(16).}: array[MAX_NODES, float32]
    k1pz* {.align(16).}: array[MAX_NODES, float32]
    k1vx* {.align(16).}: array[MAX_NODES, float32]
    k1vy* {.align(16).}: array[MAX_NODES, float32]
    k1vz* {.align(16).}: array[MAX_NODES, float32]

    k2px* {.align(16).}: array[MAX_NODES, float32]
    k2py* {.align(16).}: array[MAX_NODES, float32]
    k2pz* {.align(16).}: array[MAX_NODES, float32]
    k2vx* {.align(16).}: array[MAX_NODES, float32]
    k2vy* {.align(16).}: array[MAX_NODES, float32]
    k2vz* {.align(16).}: array[MAX_NODES, float32]

    k3px* {.align(16).}: array[MAX_NODES, float32]
    k3py* {.align(16).}: array[MAX_NODES, float32]
    k3pz* {.align(16).}: array[MAX_NODES, float32]
    k3vx* {.align(16).}: array[MAX_NODES, float32]
    k3vy* {.align(16).}: array[MAX_NODES, float32]
    k3vz* {.align(16).}: array[MAX_NODES, float32]

    k4px* {.align(16).}: array[MAX_NODES, float32]
    k4py* {.align(16).}: array[MAX_NODES, float32]
    k4pz* {.align(16).}: array[MAX_NODES, float32]
    k4vx* {.align(16).}: array[MAX_NODES, float32]
    k4vy* {.align(16).}: array[MAX_NODES, float32]
    k4vz* {.align(16).}: array[MAX_NODES, float32]

proc evalDerivatives(
  w: var SoftLattice,
  px, py, pz: ptr float32,
  vx, vy, vz: ptr float32,
  kp_x, kp_y, kp_z: ptr float32,
  kv_x, kv_y, kv_z: ptr float32
) =
  let n = w.numNodes
  ms_simd_init_forces(n, w.gx, w.gy, w.gz, addr w.mass[0], addr w.fx[0], addr w.fy[0], addr w.fz[0])
  ms_simd_eval_springs(
    w.numSprings,
    addr w.idxA[0], addr w.idxB[0],
    addr w.restLen[0], addr w.stiffness[0], addr w.damping[0],
    px, py, pz, vx, vy, vz,
    addr w.fx[0], addr w.fy[0], addr w.fz[0]
  )

  let pxA = cast[ptr UncheckedArray[float32]](px)
  let pyA = cast[ptr UncheckedArray[float32]](py)
  let pzA = cast[ptr UncheckedArray[float32]](pz)
  let vxA = cast[ptr UncheckedArray[float32]](vx)
  let vyA = cast[ptr UncheckedArray[float32]](vy)
  let vzA = cast[ptr UncheckedArray[float32]](vz)
  let kpxA = cast[ptr UncheckedArray[float32]](kp_x)
  let kpyA = cast[ptr UncheckedArray[float32]](kp_y)
  let kpzA = cast[ptr UncheckedArray[float32]](kp_z)
  let kvxA = cast[ptr UncheckedArray[float32]](kv_x)
  let kvyA = cast[ptr UncheckedArray[float32]](kv_y)
  let kvzA = cast[ptr UncheckedArray[float32]](kv_z)

  for i in 0..<n:
    let im = w.invMass[i]
    if im <= 0.0'f32:
      kpxA[i] = 0.0'f32
      kpyA[i] = 0.0'f32
      kpzA[i] = 0.0'f32
      kvxA[i] = 0.0'f32
      kvyA[i] = 0.0'f32
      kvzA[i] = 0.0'f32
      continue

    var fx = w.fx[i] - w.airDrag * vxA[i]
    var fy = w.fy[i] - w.airDrag * vyA[i]
    var fz = w.fz[i] - w.airDrag * vzA[i]

    # Floor contact penalty + Coulomb sliding friction
    let y = pyA[i]
    if y < w.floorY:
      let pen = w.floorY - y
      var fn = w.floorK * pen - w.floorC * vyA[i]
      if fn < 0.0'f32: fn = 0.0'f32
      fy += fn
      let vt2 = vxA[i] * vxA[i] + vzA[i] * vzA[i]
      if vt2 > 1e-8'f32:
        let vt = sqrtf(vt2)
        var ft = w.floorMu * fn
        let dampCap = vt * w.mass[i] * 60.0'f32
        if dampCap < ft: ft = dampCap
        fx -= ft * (vxA[i] / vt)
        fz -= ft * (vzA[i] / vt)

    # Optional rigid spherical indenter
    if w.indenter.active:
      let dx = pxA[i] - w.indenter.cx
      let dy = pyA[i] - w.indenter.cy
      let dz = pzA[i] - w.indenter.cz
      let r2 = dx * dx + dy * dy + dz * dz
      let rad = w.indenter.radius
      if r2 < rad * rad and r2 > 1e-9'f32:
        let r = sqrtf(r2)
        let nx = dx / r
        let ny = dy / r
        let nz = dz / r
        let pen = rad - r
        let vn = vxA[i] * nx + vyA[i] * ny + vzA[i] * nz
        var fn = w.indenter.stiffness * pen - w.indenter.damping * vn
        if fn < 0.0'f32: fn = 0.0'f32
        fx += fn * nx
        fy += fn * ny
        fz += fn * nz

    kpxA[i] = vxA[i]
    kpyA[i] = vyA[i]
    kpzA[i] = vzA[i]
    kvxA[i] = fx * im
    kvyA[i] = fy * im
    kvzA[i] = fz * im

proc stepRk4*(w: var SoftLattice, s: var Rk4Scratch, dt: float32) =
  let n = w.numNodes
  # Stage 1: k1 = f(y0)
  evalDerivatives(
    w, addr w.px[0], addr w.py[0], addr w.pz[0],
    addr w.vx[0], addr w.vy[0], addr w.vz[0],
    addr s.k1px[0], addr s.k1py[0], addr s.k1pz[0],
    addr s.k1vx[0], addr s.k1vy[0], addr s.k1vz[0]
  )

  # Stage 2: y_tmp = y0 + 0.5*dt*k1; k2 = f(y_tmp)
  ms_simd_rk4_stage_prep(
    n, 0.5'f32 * dt, addr w.invMass[0],
    addr w.px[0], addr w.py[0], addr w.pz[0],
    addr w.vx[0], addr w.vy[0], addr w.vz[0],
    addr s.k1px[0], addr s.k1py[0], addr s.k1pz[0],
    addr s.k1vx[0], addr s.k1vy[0], addr s.k1vz[0],
    addr s.tx[0], addr s.ty[0], addr s.tz[0],
    addr s.tvx[0], addr s.tvy[0], addr s.tvz[0]
  )
  evalDerivatives(
    w, addr s.tx[0], addr s.ty[0], addr s.tz[0],
    addr s.tvx[0], addr s.tvy[0], addr s.tvz[0],
    addr s.k2px[0], addr s.k2py[0], addr s.k2pz[0],
    addr s.k2vx[0], addr s.k2vy[0], addr s.k2vz[0]
  )

  # Stage 3: y_tmp = y0 + 0.5*dt*k2; k3 = f(y_tmp)
  ms_simd_rk4_stage_prep(
    n, 0.5'f32 * dt, addr w.invMass[0],
    addr w.px[0], addr w.py[0], addr w.pz[0],
    addr w.vx[0], addr w.vy[0], addr w.vz[0],
    addr s.k2px[0], addr s.k2py[0], addr s.k2pz[0],
    addr s.k2vx[0], addr s.k2vy[0], addr s.k2vz[0],
    addr s.tx[0], addr s.ty[0], addr s.tz[0],
    addr s.tvx[0], addr s.tvy[0], addr s.tvz[0]
  )
  evalDerivatives(
    w, addr s.tx[0], addr s.ty[0], addr s.tz[0],
    addr s.tvx[0], addr s.tvy[0], addr s.tvz[0],
    addr s.k3px[0], addr s.k3py[0], addr s.k3pz[0],
    addr s.k3vx[0], addr s.k3vy[0], addr s.k3vz[0]
  )

  # Stage 4: y_tmp = y0 + dt*k3; k4 = f(y_tmp)
  ms_simd_rk4_stage_prep(
    n, dt, addr w.invMass[0],
    addr w.px[0], addr w.py[0], addr w.pz[0],
    addr w.vx[0], addr w.vy[0], addr w.vz[0],
    addr s.k3px[0], addr s.k3py[0], addr s.k3pz[0],
    addr s.k3vx[0], addr s.k3vy[0], addr s.k3vz[0],
    addr s.tx[0], addr s.ty[0], addr s.tz[0],
    addr s.tvx[0], addr s.tvy[0], addr s.tvz[0]
  )
  evalDerivatives(
    w, addr s.tx[0], addr s.ty[0], addr s.tz[0],
    addr s.tvx[0], addr s.tvy[0], addr s.tvz[0],
    addr s.k4px[0], addr s.k4py[0], addr s.k4pz[0],
    addr s.k4vx[0], addr s.k4vy[0], addr s.k4vz[0]
  )

  # Combine: y += (dt/6) * (k1 + 2*k2 + 2*k3 + k4)
  ms_simd_rk4_combine(
    n, dt / 6.0'f32, addr w.invMass[0],
    addr w.px[0], addr w.py[0], addr w.pz[0],
    addr w.vx[0], addr w.vy[0], addr w.vz[0],
    addr s.k1px[0], addr s.k1py[0], addr s.k1pz[0],
    addr s.k2px[0], addr s.k2py[0], addr s.k2pz[0],
    addr s.k3px[0], addr s.k3py[0], addr s.k3pz[0],
    addr s.k4px[0], addr s.k4py[0], addr s.k4pz[0],
    addr s.k1vx[0], addr s.k1vy[0], addr s.k1vz[0],
    addr s.k2vx[0], addr s.k2vy[0], addr s.k2vz[0],
    addr s.k3vx[0], addr s.k3vy[0], addr s.k3vz[0],
    addr s.k4vx[0], addr s.k4vy[0], addr s.k4vz[0]
  )
