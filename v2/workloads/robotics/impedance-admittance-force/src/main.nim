import types
import contact_env
import impedance_ctrl

proc mix64(h, v: uint64): uint64 {.inline.} =
  var x = h xor v
  x = x * 1099511628211'u64
  x xor (x shr 33)

proc quantMix(h: uint64, val, scale: float64): uint64 {.inline.} =
  var s = val * scale
  if s > 2147483000.0: s = 2147483000.0
  if s < -2147483000.0: s = -2147483000.0
  let q = int32(s)
  mix64(h, uint64(cast[uint32](q)))

proc benchmark*(): uint64 {.exportc.} =
  var hash = 14695981039346656037'u64
  let env = defaultPegHoleEnv()
  var ctrl = ComplianceController(params: defaultComplianceParams())

  # Initial pose: slightly misaligned laterally (+4.2 mm, -3.5 mm) and tilted above chamfer
  var state = RobotState(
    pose: PoseSE3(
      p: [env.holeCenter[0] + 0.0042, env.holeCenter[1] - 0.0035, env.holeCenter[2] + env.pegLength + 0.015],
      R: rodriguesExp([0.045, -0.035, 0.02])
    ),
    twist: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    admOffset: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    admVel: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
  )

  let dt = 0.002 # 500 Hz force-impedance control loop
  let steps = 1100 # 2.2 seconds of insertion + human collaboration

  for step in 0 ..< steps:
    let t = float64(step) * dt
    # Nominal trajectory descends steadily into the hole, then holds at target depth
    var zTarget = env.holeCenter[2] + env.pegLength + 0.015 - 0.065 * (t / 1.0)
    let zFloor = env.holeCenter[2] + env.pegLength - 0.042
    if zTarget < zFloor: zTarget = zFloor

    let desPose = PoseSE3(
      p: [env.holeCenter[0] + 0.0025, env.holeCenter[1] - 0.0020, zTarget],
      R: mat3Identity()
    )
    let desTwist: Vec6 = [0.0, 0.0, (if t < 1.0: -0.065 else: 0.0), 0.0, 0.0, 0.0]
    let fDes: Vec6 = [0.0, 0.0, 6.0, 0.0, 0.0, 0.0]

    let fEnv = computeEnvironmentWrench(env, state, t)
    let fCmd = computeCompliantWrench(ctrl, state, desPose, desTwist, fDes, fEnv, dt)
    stepManipulatorPhysics(ctrl.params, state, fCmd, fEnv, dt)

    if (step and 7) == 0:
      for i in 0 ..< 3:
        hash = quantMix(hash, state.pose.p[i], 100000.0)
        hash = quantMix(hash, fCmd[i], 10000.0)
        hash = quantMix(hash, fEnv[i], 10000.0)
      for i in 3 ..< 6:
        hash = quantMix(hash, state.admOffset[i], 100000.0)
        hash = quantMix(hash, fCmd[i], 10000.0)

  # Verify successful compliant insertion near hole center and seated depth
  let pegTipX = state.pose.p[0] - state.pose.R[2] * env.pegLength
  let pegTipY = state.pose.p[1] - state.pose.R[5] * env.pegLength
  let pegTipZ = state.pose.p[2] - state.pose.R[8] * env.pegLength
  let tipErrXY = sqrt(
    (pegTipX - env.holeCenter[0]) * (pegTipX - env.holeCenter[0]) +
    (pegTipY - env.holeCenter[1]) * (pegTipY - env.holeCenter[1])
  )
  let finalDepth = env.holeCenter[2] - pegTipZ
  if tipErrXY > 0.005 or finalDepth < 0.035:
    return 0xDEAD0001'u64

  return hash
