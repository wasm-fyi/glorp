{.push checks: off.}
import math2d, rigid_world, shock_dag

proc fnv1a64*(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc hashF32*(h: uint64, x, scale: float32): uint64 {.inline.} =
  let s = clampf(x * scale, -2.0e9'f32, 2.0e9'f32)
  let q = cast[uint32](int32(s))
  fnv1a64(h, uint64(q))

proc hashWorld*(w: RigidWorld, hIn: uint64, stats: ShockStats): uint64 =
  var h = fnv1a64(hIn, uint64(stats.maxLayer))
  h = fnv1a64(h, uint64(stats.shockImpulses))
  for i in 0..<w.nBodies:
    h = fnv1a64(h, uint64(w.layer[i]))
    h = hashF32(h, w.posX[i], 10000.0'f32)
    h = hashF32(h, w.posY[i], 10000.0'f32)
    h = hashF32(h, w.velX[i], 1000.0'f32)
    h = hashF32(h, w.velY[i], 1000.0'f32)
    h = hashF32(h, w.omega[i], 1000.0'f32)
  h

# Scene 1: Tall 14-box vertical stack with 10x heavy cap block
proc runTowerStack*(w: var RigidWorld, hIn: uint64): (uint64, bool) =
  resetWorld(w)
  discard addBox(w, 0.0'f32, -0.5'f32, 0.0'f32, 16.0'f32, 0.5'f32, 0.0'f32, 0.7'f32, 0.05'f32)

  var boxes: array[14, int32]
  for i in 0..<14:
    let y = 0.5'f32 + float32(i) * 1.0'f32
    let dens = if i == 13: 10.0'f32 else: 1.0'f32
    let hw = if i == 13: 0.7'f32 else: 0.5'f32
    boxes[i] = addBox(w, 0.0'f32, y, 0.0'f32, hw, 0.5'f32, dens, 0.65'f32, 0.02'f32)

  var lastStats: ShockStats
  for step in 0..<90:
    lastStats = stepShockPropagation(w, 1.0'f32 / 60.0'f32, 10)

  # Self-check invariants: bottom box must not sink into ground; top box must stay stacked at ~13.5m;
  # DAG height must reflect the full 14-level stack!
  let yBot = w.posY[boxes[0]]
  let yTop = w.posY[boxes[13]]
  let ok = (yBot > 0.47'f32 and yBot < 0.53'f32) and
           (yTop > 13.25'f32 and yTop < 13.75'f32) and
           (lastStats.maxLayer >= 12)
  (hashWorld(w, hIn, lastStats), ok)

# Scene 2: 5-tier stepped pyramid struck laterally by heavy projectile
proc runPyramidImpact*(w: var RigidWorld, hIn: uint64): uint64 =
  resetWorld(w)
  discard addBox(w, 0.0'f32, -0.5'f32, 0.0'f32, 24.0'f32, 0.5'f32, 0.0'f32, 0.65'f32, 0.1'f32)

  for row in 0..<5:
    let cols = 5 - row
    let y = 0.5'f32 + float32(row) * 1.0'f32
    let xStart = -0.55'f32 * float32(cols - 1)
    for col in 0..<cols:
      let x = xStart + float32(col) * 1.10'f32
      discard addBox(w, x, y, 0.0'f32, 0.5'f32, 0.5'f32, 1.0'f32, 0.6'f32, 0.05'f32)

  # Heavy impactor box fired into mid-pyramid
  let proj = addBox(w, -5.5'f32, 2.2'f32, 0.2'f32, 0.6'f32, 0.6'f32, 6.0'f32, 0.4'f32, 0.2'f32)
  w.velX[proj] = 14.0'f32
  w.omega[proj] = -4.0'f32

  var lastStats: ShockStats
  for step in 0..<90:
    lastStats = stepShockPropagation(w, 1.0'f32 / 60.0'f32, 8)
  hashWorld(w, hIn, lastStats)

# Scene 3: Domino chain knocking into a 6-box tower
proc runDominoCascade*(w: var RigidWorld, hIn: uint64): uint64 =
  resetWorld(w)
  discard addBox(w, 0.0'f32, -0.5'f32, 0.0'f32, 24.0'f32, 0.5'f32, 0.0'f32, 0.7'f32, 0.05'f32)

  # 8 tall dominoes
  for i in 0..<8:
    let x = -6.0'f32 + float32(i) * 1.15'f32
    let ang = if i == 0: -0.28'f32 else: 0.0'f32
    let d = addBox(w, x, 1.2'f32, ang, 0.16'f32, 1.2'f32, 1.5'f32, 0.55'f32, 0.08'f32)
    if i == 0:
      w.velX[d] = 4.5'f32
      w.omega[d] = -3.2'f32

  # 6-box stack at the end of the domino row
  for k in 0..<6:
    discard addBox(w, 3.8'f32, 0.4'f32 + float32(k) * 0.8'f32, 0.0'f32, 0.45'f32, 0.4'f32, 1.0'f32, 0.65'f32, 0.05'f32)

  var lastStats: ShockStats
  for step in 0..<110:
    lastStats = stepShockPropagation(w, 1.0'f32 / 60.0'f32, 8)
  hashWorld(w, hIn, lastStats)
