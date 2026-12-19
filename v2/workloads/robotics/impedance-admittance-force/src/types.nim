type
  Vec3* = array[3, float64]
  Vec6* = array[6, float64]
  Mat3* = array[9, float64]
  Mat6* = array[36, float64]

  PoseSE3* = object
    p*: Vec3
    R*: Mat3

  RobotState* = object
    pose*: PoseSE3
    twist*: Vec6      # [vx, vy, vz, wx, wy, wz]
    admOffset*: Vec6  # Admittance compliant offset [dx, dy, dz, rx, ry, rz]
    admVel*: Vec6     # Admittance virtual velocity

  ComplianceParams* = object
    stiffnessDiag*: Vec6   # Tool-frame translational (N/m) & rotational (Nm/rad) stiffness
    dampingDiag*: Vec6     # Tool-frame translational & rotational damping
    virtMassDiag*: Vec6    # Admittance virtual inertia diag
    maxWrench*: Vec6       # Safety force/torque saturation limits
    physMass*: float64     # Physical end-effector + payload mass (kg)
    physInertia*: float64  # Physical rotational inertia (kg*m^2)

proc sqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc sin*(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cos*(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc fabs*(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

proc simd_mat6_vec*(M, v, outVec: ptr float64) {.importc, cdecl.}
proc simd_rotate_spatial_diag*(R, kdiag, kOut: ptr float64) {.importc, cdecl.}
proc simd_combine_clamp_wrench*(kErr, dVel, fFf, maxW, fCmd: ptr float64) {.importc, cdecl.}

proc mat3Identity*(): Mat3 {.inline.} =
  [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0]

proc mat3Mul*(a, b: Mat3): Mat3 =
  for i in 0 ..< 3:
    let r = i * 3
    for j in 0 ..< 3:
      result[r + j] = a[r] * b[j] + a[r + 1] * b[3 + j] + a[r + 2] * b[6 + j]

proc mat3MulTransposeLeft*(a, b: Mat3): Mat3 =
  for i in 0 ..< 3:
    for j in 0 ..< 3:
      result[i * 3 + j] = a[i] * b[j] + a[3 + i] * b[3 + j] + a[6 + i] * b[6 + j]

proc mat3Vec*(a: Mat3, v: Vec3): Vec3 {.inline.} =
  [
    a[0] * v[0] + a[1] * v[1] + a[2] * v[2],
    a[3] * v[0] + a[4] * v[1] + a[5] * v[2],
    a[6] * v[0] + a[7] * v[1] + a[8] * v[2]
  ]

proc rodriguesExp*(w: Vec3): Mat3 =
  let th2 = w[0] * w[0] + w[1] * w[1] + w[2] * w[2]
  let th = sqrt(th2)
  if th < 1.0e-11:
    return [
      1.0, -w[2], w[1],
      w[2], 1.0, -w[0],
      -w[1], w[0], 1.0
    ]
  let inv = 1.0 / th
  let ux = w[0] * inv
  let uy = w[1] * inv
  let uz = w[2] * inv
  let s = sin(th)
  let c = cos(th)
  let omc = 1.0 - c
  result = [
    c + ux * ux * omc, ux * uy * omc - uz * s, ux * uz * omc + uy * s,
    uy * ux * omc + uz * s, c + uy * uy * omc, uy * uz * omc - ux * s,
    uz * ux * omc - uy * s, uz * uy * omc + ux * s, c + uz * uz * omc
  ]

# Maps rotation error R_err = R_cur * R_des^T to SO(3) axis-angle error vector e_R
proc so3Log*(R: Mat3): Vec3 =
  let tr = R[0] + R[4] + R[8]
  var cosTh = 0.5 * (tr - 1.0)
  if cosTh > 1.0: cosTh = 1.0
  if cosTh < -1.0: cosTh = -1.0
  let vee = [
    0.5 * (R[7] - R[5]),
    0.5 * (R[2] - R[6]),
    0.5 * (R[3] - R[1])
  ]
  let sinTh = sqrt(vee[0] * vee[0] + vee[1] * vee[1] + vee[2] * vee[2])
  if sinTh < 1.0e-9:
    return vee
  var th = 0.0
  # Robust atan2-free angle recovery via sqrt(2*(1-cos)) / sin
  if cosTh >= 0.0:
    th = sinTh / (1.0 + 0.5 * (1.0 - cosTh) * (1.0 - 0.15 * (1.0 - cosTh)))
    # Refine 2 Newton steps on sin(th) = sinTh
    for _ in 0 ..< 3:
      let f = sin(th) - sinTh
      let df = cos(th)
      if fabs(df) > 1.0e-6:
        th -= f / df
  else:
    th = 3.14159265358979323846 - sinTh
    for _ in 0 ..< 3:
      let f = sin(th) - sinTh
      let df = cos(th)
      if fabs(df) > 1.0e-6:
        th -= f / df
  let scale = th / sinTh
  result = [vee[0] * scale, vee[1] * scale, vee[2] * scale]
