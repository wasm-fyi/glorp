{.push checks: off.}
import math2d, world, tgs_solver

proc hashEngineState*(eng: TgsEngine, impSum: float32, h_in: uint64): uint64 =
  var h = h_in
  for i in 0..<eng.world.count:
    h = mix64(h xor uint64(canonicalBits(eng.world.posX[i])))
    h = mix64(h xor uint64(canonicalBits(eng.world.posY[i])))
    h = mix64(h xor uint64(canonicalBits(eng.world.rotC[i])))
    h = mix64(h xor uint64(canonicalBits(eng.world.rotS[i])))
    h = mix64(h xor uint64(canonicalBits(eng.world.velX[i])))
    h = mix64(h xor uint64(canonicalBits(eng.world.velY[i])))
    h = mix64(h xor uint64(canonicalBits(eng.world.omega[i])))
  h = mix64(h xor uint64(canonicalBits(impSum)))
  return h

# Scene 1: 9-high Pyramid + 20:1 Heavy-on-Light Tower (jitter-free TGS stacking showcase)
proc runSceneStacking*(eng: var TgsEngine, h_in: uint64): uint64 =
  resetEngine(eng)
  addTerrainSegment(eng.world, -30.0'f32, 0.0'f32, 30.0'f32, 0.0'f32, 0.75'f32)

  # 8-row pyramid (36 boxes)
  let baseRows = 8
  for row in 0..<baseRows:
    let cols = baseRows - row
    let y = 0.4'f32 + float32(row) * 0.805'f32
    let startX = -0.5'f32 * float32(cols - 1) * 0.86'f32 - 3.5'f32
    for c in 0..<cols:
      let x = startX + float32(c) * 0.86'f32
      discard addBox(eng.world, x, y, 0.0'f32, 0.4'f32, 0.4'f32, 1.0'f32, 0.65'f32, 0.02'f32)

  # High-mass-ratio vertical tower (7 light 1 kg boxes supporting a 20 kg capstone)
  for r in 0..<7:
    let y = 0.35'f32 + float32(r) * 0.705'f32
    discard addBox(eng.world, 5.5'f32, y, 0.0'f32, 0.48'f32, 0.35'f32, 1.0'f32, 0.7'f32, 0.0'f32)
  discard addBox(eng.world, 5.5'f32, 0.35'f32 + 7.0'f32 * 0.705'f32 + 0.15'f32, 0.0'f32, 0.85'f32, 0.5'f32, 20.0'f32, 0.7'f32, 0.0'f32)

  var h = h_in
  var lastImp = 0.0'f32
  for f in 0..<80:
    lastImp = stepTgsSoft(eng, 1.0'f32 / 60.0'f32, 8)
    if (f and 15) == 15:
      h = mix64(h xor uint64(eng.np.manifoldCount))
  return hashEngineState(eng, lastImp, h)

# Scene 2: 50:1 High-Mass-Ratio Wrecking Chain & Suspension Bridge
proc runSceneHighMassJoints*(eng: var TgsEngine, h_in: uint64): uint64 =
  resetEngine(eng)
  addTerrainSegment(eng.world, -30.0'f32, 0.0'f32, 30.0'f32, 0.0'f32, 0.7'f32)

  # Static ceiling anchor
  let anc = addBox(eng.world, 0.0'f32, 11.0'f32, 0.0'f32, 0.4'f32, 0.25'f32, 0.0'f32, 0.5'f32, 0.0'f32, -1)
  var prev = anc
  for i in 0..<7:
    let x = float32(i + 1) * 0.95'f32
    let link = addBox(eng.world, x, 11.0'f32, 0.0'f32, 0.48'f32, 0.14'f32, 1.0'f32, 0.5'f32, 0.0'f32, -1)
    discard addRevoluteJoint(eng.world, prev, link, v2(x - 0.475'f32, 11.0'f32), 60.0'f32, 1.0'f32)
    prev = link

  # Massive 50 kg wrecking ball at the end of the 1 kg chain!
  let ball = addCircle(eng.world, 7.65'f32, 11.0'f32, 0.75'f32, 50.0'f32, 0.5'f32, 0.2'f32, -1)
  discard addRevoluteJoint(eng.world, prev, ball, v2(7.125'f32, 11.0'f32), 60.0'f32, 1.0'f32)

  # Target crate wall waiting below the wrecking ball arc
  for col in 0..<3:
    for row in 0..<6:
      let bx = -1.2'f32 + float32(col) * 0.85'f32
      let by = 0.42'f32 + float32(row) * 0.85'f32
      discard addBox(eng.world, bx, by, 0.0'f32, 0.4'f32, 0.42'f32, 1.5'f32, 0.6'f32, 0.08'f32)

  var h = h_in
  var lastImp = 0.0'f32
  for f in 0..<95:
    lastImp = stepTgsSoft(eng, 1.0'f32 / 60.0'f32, 8)
    if (f and 15) == 15:
      h = mix64(h xor uint64(eng.np.manifoldCount))
  return hashEngineState(eng, lastImp, h)

# Scene 3: Soft-Suspension Wheeled Vehicle driving over Sloped Terrain into Crates
proc runSceneVehicle*(eng: var TgsEngine, h_in: uint64): uint64 =
  resetEngine(eng)
  # Undulating multi-segment terrain
  addTerrainSegment(eng.world, -15.0'f32, 0.0'f32, -2.0'f32, 0.0'f32, 0.85'f32)
  addTerrainSegment(eng.world, -2.0'f32, 0.0'f32, 3.0'f32, 1.1'f32, 0.85'f32)
  addTerrainSegment(eng.world, 3.0'f32, 1.1'f32, 8.0'f32, 0.4'f32, 0.85'f32)
  addTerrainSegment(eng.world, 8.0'f32, 0.4'f32, 14.0'f32, 1.4'f32, 0.85'f32)
  addTerrainSegment(eng.world, 14.0'f32, 1.4'f32, 28.0'f32, 1.4'f32, 0.85'f32)

  # Vehicle chassis composed of two welded parts (groupId = -2 prevents wheel-chassis overlap)
  let chassis = addBox(eng.world, -9.0'f32, 1.55'f32, 0.0'f32, 1.45'f32, 0.32'f32, 10.0'f32, 0.5'f32, 0.05'f32, -2)
  let cabin   = addBox(eng.world, -9.2'f32, 2.15'f32, 0.0'f32, 0.72'f32, 0.28'f32, 3.0'f32, 0.5'f32, 0.05'f32, -2)
  discard addWeldJoint(eng.world, chassis, cabin, v2(-9.2'f32, 1.87'f32), 25.0'f32, 0.9'f32)

  # Rear & front motorized wheels suspended by soft springs + revolute axles
  let wRear  = addCircle(eng.world, -10.1'f32, 0.85'f32, 0.48'f32, 2.2'f32, 1.1'f32, 0.05'f32, -2)
  let wFront = addCircle(eng.world, -7.9'f32,  0.85'f32, 0.48'f32, 2.2'f32, 1.1'f32, 0.05'f32, -2)

  discard addRevoluteJoint(eng.world, chassis, wRear,  v2(-10.1'f32, 0.85'f32), 12.0'f32, 0.75'f32, -14.0'f32, 42.0'f32)
  discard addRevoluteJoint(eng.world, chassis, wFront, v2(-7.9'f32,  0.85'f32), 12.0'f32, 0.75'f32, -14.0'f32, 42.0'f32)
  discard addSpringJoint(eng.world, chassis, wRear,  v2(-10.1'f32, 1.55'f32), v2(-10.1'f32, 0.85'f32), 5.5'f32, 0.7'f32)
  discard addSpringJoint(eng.world, chassis, wFront, v2(-7.9'f32,  1.55'f32), v2(-7.9'f32,  0.85'f32), 5.5'f32, 0.7'f32)

  # Stack of crates downrange on the plateau
  for row in 0..<5:
    let cy = 1.8'f32 + float32(row) * 0.72'f32
    discard addBox(eng.world, 16.5'f32, cy, 0.0'f32, 0.36'f32, 0.36'f32, 1.2'f32, 0.6'f32, 0.1'f32)
    discard addBox(eng.world, 17.4'f32, cy, 0.0'f32, 0.36'f32, 0.36'f32, 1.2'f32, 0.6'f32, 0.1'f32)

  var h = h_in
  var lastImp = 0.0'f32
  for f in 0..<95:
    lastImp = stepTgsSoft(eng, 1.0'f32 / 60.0'f32, 8)
    if (f and 15) == 15:
      h = mix64(h xor uint64(eng.np.manifoldCount))
  return hashEngineState(eng, lastImp, h)
