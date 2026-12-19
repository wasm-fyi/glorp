import mac_grid
import apic_sim

var gWorld: ApicWorld

proc fnv1aU64(hIn: uint64, v: uint64): uint64 {.inline.} =
  var h = hIn
  for s in [0, 8, 16, 24, 32, 40, 48, 56]:
    h = h xor ((v shr s) and 0xFF'u64)
    h *= 1099511628211'u64
  return h

proc benchmark*(): uint64 {.exportc.} =
  var h: uint64 = 14695981039346656037'u64

  # 1. Exact Angular Momentum Conservation Test (Jiang et al. 2015 Theorem 1):
  # Verify rigid-body rotating fluid sphere preserves L_z across P2G -> G2P!
  initVortexTest(gWorld)
  let lzBefore = computeTotalAngularMomentumZ(gWorld)
  p2g(gWorld, false)
  g2p(gWorld)
  let lzAfter = computeTotalAngularMomentumZ(gWorld)
  let lzDiff = if lzAfter > lzBefore: lzAfter - lzBefore else: lzBefore - lzAfter
  let lzBase = if lzBefore < 0.0: -lzBefore else: lzBefore
  if lzBase < 1e-3 or (lzDiff / lzBase) > 5e-3:
    return 0xDEAD0001'u64

  h = fnv1aU64(h, cast[uint64](int64(lzAfter * 1048576.0)))

  # 2. Full 3D APIC Dam-Break + Weir Splash Simulation (12 timesteps, PCG pressure projection)
  initDamBreak(gWorld)
  const Dt = 0.0045'f32
  const Steps = 12

  for step in 0..<Steps:
    p2g(gWorld, true)
    applyGravity(gWorld.grid, Dt)
    enforceSolidBoundaries(gWorld.grid)
    projectPressure(gWorld.grid, Dt)
    g2p(gWorld)
    advectParticles(gWorld, Dt)

    # Fold per-step solver residual and angular momentum into checksum
    h = fnv1aU64(h, uint64(gWorld.grid.lastCgIters))
    h = fnv1aU64(h, cast[uint64](int64(gWorld.grid.lastCgResidual * 1048576.0'f32)))

  # Verify particles stayed bounded and settled downward under gravity
  var avgY = 0.0'f64
  var ke = 0.0'f64
  for idx in 0..<gWorld.numParticles:
    let p = addr gWorld.particles[idx]
    avgY += float64(p.py)
    ke += 0.5 * float64(p.vx * p.vx + p.vy * p.vy + p.vz * p.vz)
    let qPos = int64(p.px * 65536.0'f32) xor (int64(p.py * 65536.0'f32) shl 20) xor (int64(p.pz * 65536.0'f32) shl 40)
    let qVel = int64(p.vx * 65536.0'f32) xor (int64(p.cy[0] * 1024.0'f32) shl 24)
    h = fnv1aU64(h, cast[uint64](qPos))
    h = fnv1aU64(h, cast[uint64](qVel))

  avgY /= float64(gWorld.numParticles)
  if avgY <= 0.0'f64 or avgY >= 0.8'f64 or ke <= 0.1'f64:
    return 0xDEAD0002'u64

  h = fnv1aU64(h, cast[uint64](int64(ke * 65536.0)))
  return h
