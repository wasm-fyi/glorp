{.push checks: off.}
import math2d, world, tgs_solver, scenes

var gEngine: TgsEngine

proc selfCheck(): uint64 =
  # 1. Verify 20:1 heavy-on-light 4-box stack settles cleanly with TGS soft substeps
  resetEngine(gEngine)
  addTerrainSegment(gEngine.world, -10.0'f32, 0.0'f32, 10.0'f32, 0.0'f32, 0.7'f32)
  let b0 = addBox(gEngine.world, 0.0'f32, 0.4'f32, 0.0'f32, 0.5'f32, 0.4'f32, 1.0'f32)
  let b1 = addBox(gEngine.world, 0.0'f32, 1.2'f32, 0.0'f32, 0.5'f32, 0.4'f32, 1.0'f32)
  let b2 = addBox(gEngine.world, 0.0'f32, 2.0'f32, 0.0'f32, 0.5'f32, 0.4'f32, 1.0'f32)
  let cap = addBox(gEngine.world, 0.0'f32, 2.9'f32, 0.0'f32, 0.8'f32, 0.5'f32, 20.0'f32)
  for f in 0..<40:
    discard stepTgsSoft(gEngine, 1.0'f32 / 60.0'f32, 8)
  if gEngine.world.posY[b0] < 0.30'f32 or gEngine.world.posY[b0] > 0.50'f32: return 0xDEAD0001'u64
  if gEngine.world.posY[b1] < 1.05'f32 or gEngine.world.posY[b2] < 1.80'f32: return 0xDEAD0002'u64
  if gEngine.world.posY[cap] < 2.65'f32: return 0xDEAD0003'u64

  # 2. Verify high-mass-ratio revolute joint keeps anchor stretch bounded
  resetEngine(gEngine)
  let anc = addBox(gEngine.world, 0.0'f32, 5.0'f32, 0.0'f32, 0.3'f32, 0.3'f32, 0.0'f32, 0.5'f32, 0.0'f32, -1)
  let heavy = addCircle(gEngine.world, 1.5'f32, 5.0'f32, 0.5'f32, 40.0'f32, 0.5'f32, 0.0'f32, -1)
  discard addRevoluteJoint(gEngine.world, anc, heavy, v2(0.5'f32, 5.0'f32), 60.0'f32, 1.0'f32)
  for f in 0..<30:
    discard stepTgsSoft(gEngine, 1.0'f32 / 60.0'f32, 8)
  let qa = Rot(c: gEngine.world.rotC[anc], s: gEngine.world.rotS[anc])
  let qb = Rot(c: gEngine.world.rotC[heavy], s: gEngine.world.rotS[heavy])
  let wa = v2(gEngine.world.posX[anc], gEngine.world.posY[anc]) + rotMulV(qa, gEngine.world.joints[0].localAnchorA)
  let wb = v2(gEngine.world.posX[heavy], gEngine.world.posY[heavy]) + rotMulV(qb, gEngine.world.joints[0].localAnchorB)
  if len(wb - wa) > 0.12'f32: return 0xDEAD0004'u64

  return 0'u64

proc benchmark*(): uint64 {.exportc.} =
  let err = selfCheck()
  if err != 0'u64:
    return err

  var h = 0x544753534F465432'u64 # "TGSSOFT2"
  h = runSceneStacking(gEngine, h)
  h = runSceneHighMassJoints(gEngine, h)
  h = runSceneVehicle(gEngine, h)
  return h
