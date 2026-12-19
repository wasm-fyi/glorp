{.push checks: off.}
import world, broadphase, narrowphase, soft_constraints

proc tgs_simd_integrate_velocities(
  count: int32, gx_dt, gy_dt, lin_damp_factor, ang_damp_factor: float32,
  inv_mass, vel_x, vel_y, omega: ptr float32
) {.importc.}

proc tgs_simd_integrate_positions(
  count: int32, h: float32,
  inv_mass, vel_x, vel_y, omega, pos_x, pos_y, delta_pos_x, delta_pos_y, delta_angle, rot_c, rot_s: ptr float32
) {.importc.}

proc tgs_simd_compute_aabbs(
  count: int32,
  pos_x, pos_y, rot_c, rot_s, half_w, half_h, aabb_min_x, aabb_min_y, aabb_max_x, aabb_max_y: ptr float32
) {.importc.}

type
  TgsEngine* = object
    world*: TgsWorld
    bp*: Broadphase
    np*: Narrowphase
    cb*: ConstraintBuffer

proc resetEngine*(eng: var TgsEngine) =
  resetWorld(eng.world)
  resetNarrowphase(eng.np)

proc stepTgsSoft*(eng: var TgsEngine, dt: float32, substeps: int32): float32 =
  let n = eng.world.count
  if n <= 0: return 0.0'f32

  # 1. Update body AABBs via SIMD128 kernel & run SAP broadphase + narrowphase
  tgs_simd_compute_aabbs(
    n,
    addr eng.world.posX[0], addr eng.world.posY[0],
    addr eng.world.rotC[0], addr eng.world.rotS[0],
    addr eng.world.halfW[0], addr eng.world.halfH[0],
    addr eng.world.aabbMinX[0], addr eng.world.aabbMinY[0],
    addr eng.world.aabbMaxX[0], addr eng.world.aabbMaxY[0]
  )
  detectCollisions(eng.np, eng.bp, eng.world)

  # Reset incremental substep displacement buffers
  for i in 0..<n:
    eng.world.deltaPosX[i] = 0.0'f32
    eng.world.deltaPosY[i] = 0.0'f32
    eng.world.deltaAngle[i] = 0.0'f32

  let h = dt / float32(substeps)

  # 2. Prepare soft contact & joint constraints for substep size h
  prepareConstraints(eng.cb, eng.world, eng.np, h)

  # 3. TGS Soft-Substepped Integration Loop
  let linDamp = 1.0'f32 / (1.0'f32 + h * eng.world.linDamping)
  let angDamp = 1.0'f32 / (1.0'f32 + h * eng.world.angDamping)
  let gxH = eng.world.gravityX * h
  let gyH = eng.world.gravityY * h

  for s in 0..<substeps:
    # 3a. Integrate forces for substep h (SIMD128)
    tgs_simd_integrate_velocities(
      n, gxH, gyH, linDamp, angDamp,
      addr eng.world.invMass[0],
      addr eng.world.velX[0], addr eng.world.velY[0], addr eng.world.omega[0]
    )

    # 3b. Warm-start from previous substep's converged per-substep impulse
    warmStartSubstep(eng.cb, eng.world, 0.85'f32)

    # 3c. Solve soft contacts & joints WITH bias (soft spring stabilization)
    solveJointsSubstep(eng.cb, eng.world, h, true)
    solveContactsSubstep(eng.cb, eng.world, h, true)

    # 3d. Integrate positions & incremental substep deltas (SIMD128)
    tgs_simd_integrate_positions(
      n, h,
      addr eng.world.invMass[0],
      addr eng.world.velX[0], addr eng.world.velY[0], addr eng.world.omega[0],
      addr eng.world.posX[0], addr eng.world.posY[0],
      addr eng.world.deltaPosX[0], addr eng.world.deltaPosY[0], addr eng.world.deltaAngle[0],
      addr eng.world.rotC[0], addr eng.world.rotS[0]
    )

    # 3e. Relax pass (bias = false) to eliminate bounce/overshoot energy!
    solveJointsSubstep(eng.cb, eng.world, h, false)
    solveContactsSubstep(eng.cb, eng.world, h, false)

    # Clear one-shot restitution bias after substep 0
    if s == 0:
      for i in 0..<eng.cb.contactCount:
        eng.cb.contacts[i].pts[0].restitutionBias = 0.0'f32
        eng.cb.contacts[i].pts[1].restitutionBias = 0.0'f32

  # 4. Persist converged per-substep warm-start impulses
  return storeWarmStart(eng.cb, eng.world, eng.np)
