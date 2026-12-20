import types

type
  ComplianceController* = object
    params*: ComplianceParams
    Kworld*: Mat6
    Dworld*: Mat6

proc defaultComplianceParams*(): ComplianceParams =
  ComplianceParams(
    # Soft laterally (x,y) & rotationally (rx,ry) for chamfer alignment, stiffer in Z insertion
    stiffnessDiag: [320.0, 320.0, 950.0, 28.0, 28.0, 40.0],
    dampingDiag:   [38.0, 38.0, 68.0, 3.6, 3.6, 4.5],
    virtMassDiag:  [2.5, 2.5, 3.2, 0.18, 0.18, 0.22],
    maxWrench:     [120.0, 120.0, 160.0, 22.0, 22.0, 22.0],
    physMass:      3.4,
    physInertia:   0.14
  )

# Updates world-frame 6x6 K and D matrices using SIMD128 congruence transform Rb * diag * Rb^T
proc updateSpatialMatrices*(ctrl: var ComplianceController, R: Mat3) =
  simd_rotate_spatial_diag(
    addr R[0],
    addr ctrl.params.stiffnessDiag[0],
    addr ctrl.Kworld[0]
  )
  simd_rotate_spatial_diag(
    addr R[0],
    addr ctrl.params.dampingDiag[0],
    addr ctrl.Dworld[0]
  )

# Computes compliant Cartesian wrench + updates inner admittance virtual mass-damper offset
proc computeCompliantWrench*(
  ctrl: var ComplianceController,
  state: var RobotState,
  desPose: PoseSE3,
  desTwist: Vec6,
  fDesired: Vec6,
  fExtMeas: Vec6,
  dt: float64
): Vec6 =
  ctrl.updateSpatialMatrices(state.pose.R)

  # 1. Outer-loop Admittance filter: M_a * dd_off + D_a * d_off + K_a * off = F_ext - F_des
  # Integrates compliant reference offset cleanly using semi-implicit Euler
  for i in 0 ..< 6:
    let fNet = fExtMeas[i] - fDesired[i]
    let ka = ctrl.params.stiffnessDiag[i] * 1.4
    let da = ctrl.params.dampingDiag[i] * 1.25
    let acc = (fNet - da * state.admVel[i] - ka * state.admOffset[i]) / ctrl.params.virtMassDiag[i]
    state.admVel[i] += acc * dt
    state.admOffset[i] += state.admVel[i] * dt

  # 2. Target pose shifted by admittance compliance offset
  let refPos = [
    desPose.p[0] + state.admOffset[0],
    desPose.p[1] + state.admOffset[1],
    desPose.p[2] + state.admOffset[2]
  ]
  let dRot = rodriguesExp([state.admOffset[3], state.admOffset[4], state.admOffset[5]])
  let refRot = mat3Mul(dRot, desPose.R)

  # 3. 6-DOF pose & twist error: e_p = p - p_ref, e_R = log(R * R_ref^T)
  var rrT: Mat3
  for i in 0 ..< 3:
    for j in 0 ..< 3:
      rrT[i * 3 + j] =
        state.pose.R[i * 3] * refRot[j * 3] +
        state.pose.R[i * 3 + 1] * refRot[j * 3 + 1] +
        state.pose.R[i * 3 + 2] * refRot[j * 3 + 2]
  let eRot = so3Log(rrT)

  var poseErr: Vec6 = [
    state.pose.p[0] - refPos[0],
    state.pose.p[1] - refPos[1],
    state.pose.p[2] - refPos[2],
    eRot[0], eRot[1], eRot[2]
  ]
  var velErr: Vec6
  for i in 0 ..< 6:
    velErr[i] = state.twist[i] - (desTwist[i] + state.admVel[i])

  # 4. SIMD128 6x6 K * e_x and D * e_v, then combined & clamped control wrench
  var kTerm: Vec6
  var dTerm: Vec6
  simd_mat6_vec(addr ctrl.Kworld[0], addr poseErr[0], addr kTerm[0])
  simd_mat6_vec(addr ctrl.Dworld[0], addr velErr[0], addr dTerm[0])

  var fFf: Vec6
  for i in 0 ..< 6:
    fFf[i] = -fDesired[i]
  simd_combine_clamp_wrench(
    addr kTerm[0],
    addr dTerm[0],
    addr fFf[0],
    addr ctrl.params.maxWrench[0],
    addr result[0]
  )

proc stepManipulatorPhysics*(
  params: ComplianceParams,
  state: var RobotState,
  fCmd: Vec6,
  fEnv: Vec6,
  dt: float64
) =
  let invM = 1.0 / params.physMass
  let invI = 1.0 / params.physInertia
  for i in 0 ..< 3:
    let acc = (fCmd[i] + fEnv[i] - 4.5 * state.twist[i]) * invM
    state.twist[i] += acc * dt
    state.pose.p[i] += state.twist[i] * dt
  for i in 3 ..< 6:
    let alpha = (fCmd[i] + fEnv[i] - 0.35 * state.twist[i]) * invI
    state.twist[i] += alpha * dt

  let dR = rodriguesExp([state.twist[3] * dt, state.twist[4] * dt, state.twist[5] * dt])
  state.pose.R = mat3Mul(dR, state.pose.R)
