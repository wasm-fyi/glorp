import types

type
  PegHoleEnv* = object
    holeCenter*: Vec3     # (x, y, z) top entrance of the hole
    holeRadius*: float64  # Hole inner radius (m)
    pegRadius*: float64   # Peg outer radius (m)
    pegLength*: float64   # Peg shaft length (m)
    chamferWidth*: float64
    wallStiffness*: float64
    wallDamping*: float64
    frictionMu*: float64

proc defaultPegHoleEnv*(): PegHoleEnv =
  PegHoleEnv(
    holeCenter: [0.45, -0.10, 0.20],
    holeRadius: 0.0205,
    pegRadius: 0.0195,
    pegLength: 0.080,
    chamferWidth: 0.006,
    wallStiffness: 18000.0,
    wallDamping: 120.0,
    frictionMu: 0.18
  )

# Computes 6-DOF physical contact wrench + human-collaboration disturbance on the peg.
# Returns F_env (force/torque acting ON the end-effector from environment & human).
proc computeEnvironmentWrench*(
  env: PegHoleEnv,
  state: RobotState,
  t: float64
): Vec6 =
  var fEnv: Vec6

  # Peg tip position in world frame (peg axis is local -Z of end-effector)
  let pegAxis = [ -state.pose.R[2], -state.pose.R[5], -state.pose.R[8] ]
  let tipPos = [
    state.pose.p[0] + pegAxis[0] * env.pegLength,
    state.pose.p[1] + pegAxis[1] * env.pegLength,
    state.pose.p[2] + pegAxis[2] * env.pegLength
  ]

  let dx = tipPos[0] - env.holeCenter[0]
  let dy = tipPos[1] - env.holeCenter[1]
  let radial = sqrt(dx * dx + dy * dy)
  let clearance = env.holeRadius - env.pegRadius
  let depth = env.holeCenter[2] - tipPos[2]  # > 0 means below top plane

  # 1. Chamfer / surface contact when peg tip is above or at rim outside hole clearance
  if depth > 0.0 and radial > clearance:
    if depth < 0.012:
      # Chamfer / rim collision pushing peg axially up and radially toward hole center
      let penZ = depth
      let fz = env.wallStiffness * penZ - env.wallDamping * state.twist[2]
      if fz > 0.0:
        fEnv[2] += fz
        let invR = 1.0 / (radial + 1.0e-9)
        let nx = -dx * invR
        let ny = -dy * invR
        # Chamfer normal guide + Coulomb sliding friction
        let fGuide = 0.45 * fz
        fEnv[0] += fGuide * nx - env.frictionMu * fz * (state.twist[0] / (fabs(state.twist[0]) + 0.02))
        fEnv[1] += fGuide * ny - env.frictionMu * fz * (state.twist[1] / (fabs(state.twist[1]) + 0.02))
    else:
      # Bore wall elastic contact inside hole
      let penR = radial - clearance
      let invR = 1.0 / (radial + 1.0e-9)
      let nx = -dx * invR
      let ny = -dy * invR
      let vRad = -(state.twist[0] * nx + state.twist[1] * ny)
      let fRad = env.wallStiffness * penR + env.wallDamping * vRad
      if fRad > 0.0:
        fEnv[0] += fRad * nx
        fEnv[1] += fRad * ny
        # Moment arm from end-effector origin to peg tip: r x F
        let rx = tipPos[0] - state.pose.p[0]
        let ry = tipPos[1] - state.pose.p[1]
        let rz = tipPos[2] - state.pose.p[2]
        fEnv[3] += ry * 0.0 - rz * (fRad * ny)
        fEnv[4] += rz * (fRad * nx) - rx * 0.0
        fEnv[5] += rx * (fRad * ny) - ry * (fRad * nx)

  # 2. Hole bottom stop at depth >= 0.045 m
  if depth > 0.045:
    let penB = depth - 0.045
    let fz = env.wallStiffness * penB - env.wallDamping * state.twist[2]
    if fz > 0.0:
      fEnv[2] += fz

  # 3. Tilt restoring contact torque inside bore when peg axis tilts against wall
  if depth > 0.004 and radial <= clearance + 0.004:
    # Ideal insertion axis is [0, 0, -1], so pegAxis[0], pegAxis[1] indicate tilt
    let tiltMoment = 18.0
    fEnv[3] += tiltMoment * pegAxis[1]
    fEnv[4] -= tiltMoment * pegAxis[0]

  # 4. Collaborative human hand push/twist perturbation between t = 1.1s and t = 1.7s
  if t >= 1.1 and t <= 1.7:
    let phase = (t - 1.1) * (3.14159265358979323846 / 0.6)
    let pulse = sin(phase)
    fEnv[0] += 14.0 * pulse
    fEnv[1] -= 9.5 * pulse
    fEnv[5] += 1.4 * pulse

  result = fEnv
