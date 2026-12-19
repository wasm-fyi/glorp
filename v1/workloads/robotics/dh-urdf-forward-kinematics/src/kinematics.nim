proc c_sin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_sqrt(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

const
  PI* = 3.14159265358979323846'f64
  MAX_DOF* = 8

type
  Vec3* = object
    x*, y*, z*: float64

  Quat* = object
    w*, x*, y*, z*: float64

  # Row-major 4x4 SE(3) homogeneous transformation matrix
  Se3* = object
    m*: array[16, float64]

  DhKind* = enum
    dhStandard
    dhModified

  JointKind* = enum
    jkRevolute
    jkPrismatic
    jkFixed

  DhLink* = object
    a*: float64
    alpha*: float64
    d*: float64
    thetaOffset*: float64
    kind*: JointKind

  UrdfJoint* = object
    xyz*: Vec3
    rpy*: Vec3
    axis*: Vec3
    kind*: JointKind

  KinematicResult* = object
    eePose*: Se3
    eePos*: Vec3
    eeQuat*: Quat
    jacobian*: array[6, array[MAX_DOF, float64]] # 6 x dof
    dof*: int
    manipulability*: float64

proc v3*(x, y, z: float64): Vec3 {.inline.} =
  Vec3(x: x, y: y, z: z)

proc cross*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.y * b.z - a.z * b.y, y: a.z * b.x - a.x * b.z, z: a.x * b.y - a.y * b.x)

proc sub*(a, b: Vec3): Vec3 {.inline.} =
  Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)

proc se3Identity*(): Se3 {.inline.} =
  var r: Se3
  r.m[0] = 1.0; r.m[5] = 1.0; r.m[10] = 1.0; r.m[15] = 1.0
  r

proc se3Mul*(a, b: Se3): Se3 =
  var r: Se3
  for row in 0 ..< 4:
    let r4 = row * 4
    for col in 0 ..< 4:
      r.m[r4 + col] =
        a.m[r4 + 0] * b.m[0 + col] +
        a.m[r4 + 1] * b.m[4 + col] +
        a.m[r4 + 2] * b.m[8 + col] +
        a.m[r4 + 3] * b.m[12 + col]
  r

proc se3Pos*(t: Se3): Vec3 {.inline.} =
  Vec3(x: t.m[3], y: t.m[7], z: t.m[11])

proc se3ZAxis*(t: Se3): Vec3 {.inline.} =
  Vec3(x: t.m[2], y: t.m[6], z: t.m[10])

proc se3TransformVec*(t: Se3, v: Vec3): Vec3 {.inline.} =
  Vec3(
    x: t.m[0] * v.x + t.m[1] * v.y + t.m[2] * v.z,
    y: t.m[4] * v.x + t.m[5] * v.y + t.m[6] * v.z,
    z: t.m[8] * v.x + t.m[9] * v.y + t.m[10] * v.z
  )

proc se3FromDhStandard(a, alpha, d, theta: float64): Se3 =
  let ct = c_cos(theta)
  let st = c_sin(theta)
  let ca = c_cos(alpha)
  let sa = c_sin(alpha)
  var r: Se3
  r.m = [
    ct, -st * ca,  st * sa, a * ct,
    st,  ct * ca, -ct * sa, a * st,
    0.0, sa,       ca,      d,
    0.0, 0.0,      0.0,     1.0
  ]
  r

proc se3FromDhModified(a, alpha, d, theta: float64): Se3 =
  let ct = c_cos(theta)
  let st = c_sin(theta)
  let ca = c_cos(alpha)
  let sa = c_sin(alpha)
  var r: Se3
  r.m = [
    ct,      -st,       0.0,  a,
    st * ca,  ct * ca, -sa,  -sa * d,
    st * sa,  ct * sa,  ca,   ca * d,
    0.0,      0.0,      0.0,  1.0
  ]
  r

proc se3FromUrdfOrigin(xyz, rpy: Vec3): Se3 =
  let cr = c_cos(rpy.x); let sr = c_sin(rpy.x)
  let cp = c_cos(rpy.y); let sp = c_sin(rpy.y)
  let cy = c_cos(rpy.z); let sy = c_sin(rpy.z)
  var r: Se3
  r.m = [
    cy * cp, cy * sp * sr - sy * cr, cy * sp * cr + sy * sr, xyz.x,
    sy * cp, sy * sp * sr + cy * cr, sy * sp * cr - cy * sr, xyz.y,
    -sp,     cp * sr,                cp * cr,                xyz.z,
    0.0,     0.0,                    0.0,                    1.0
  ]
  r

proc se3FromAxisAngle(axis: Vec3, angle: float64): Se3 =
  let norm = c_sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z)
  if norm < 1e-12:
    return se3Identity()
  let ux = axis.x / norm
  let uy = axis.y / norm
  let uz = axis.z / norm
  let c = c_cos(angle)
  let s = c_sin(angle)
  let t = 1.0 - c
  var r: Se3
  r.m = [
    t*ux*ux + c,      t*ux*uy - s*uz, t*ux*uz + s*uy, 0.0,
    t*ux*uy + s*uz,   t*uy*uy + c,    t*uy*uz - s*ux, 0.0,
    t*ux*uz - s*uy,   t*uy*uz + s*ux, t*uz*uz + c,    0.0,
    0.0,              0.0,            0.0,            1.0
  ]
  r

proc se3FromTranslation(v: Vec3): Se3 =
  var r = se3Identity()
  r.m[3] = v.x; r.m[7] = v.y; r.m[11] = v.z
  r

# Shepperd's method for robust SO(3) -> Quaternion extraction
proc se3ToQuat*(t: Se3): Quat =
  let m00 = t.m[0]; let m11 = t.m[5]; let m22 = t.m[10]
  let tr = m00 + m11 + m22
  if tr > 0.0:
    let s = c_sqrt(tr + 1.0) * 2.0
    Quat(w: 0.25 * s, x: (t.m[9] - t.m[6]) / s, y: (t.m[2] - t.m[8]) / s, z: (t.m[4] - t.m[1]) / s)
  elif (m00 > m11) and (m00 > m22):
    let s = c_sqrt(1.0 + m00 - m11 - m22) * 2.0
    Quat(w: (t.m[9] - t.m[6]) / s, x: 0.25 * s, y: (t.m[1] + t.m[4]) / s, z: (t.m[2] + t.m[8]) / s)
  elif m11 > m22:
    let s = c_sqrt(1.0 + m11 - m00 - m22) * 2.0
    Quat(w: (t.m[2] - t.m[8]) / s, x: (t.m[1] + t.m[4]) / s, y: 0.25 * s, z: (t.m[6] + t.m[9]) / s)
  else:
    let s = c_sqrt(1.0 + m22 - m00 - m11) * 2.0
    Quat(w: (t.m[4] - t.m[1]) / s, x: (t.m[2] + t.m[8]) / s, y: (t.m[6] + t.m[9]) / s, z: 0.25 * s)

# Compute Yoshikawa manipulability sqrt(det(J * J^T)) via 6x6 Cholesky/LDL^T
proc computeManipulability(jac: array[6, array[MAX_DOF, float64]], dof: int): float64 =
  var a: array[6, array[6, float64]]
  for r in 0 ..< 6:
    for c in 0 ..< 6:
      var s = 0.0
      for k in 0 ..< dof:
        s += jac[r][k] * jac[c][k]
      a[r][c] = s

  # Gaussian elimination with partial pivoting for exact det(J*J^T)
  var det = 1.0
  for i in 0 ..< 6:
    var piv = i
    var best = c_fabs(a[i][i])
    for r in (i + 1) ..< 6:
      let v = c_fabs(a[r][i])
      if v > best:
        best = v
        piv = r
    if best < 1e-18:
      return 0.0
    if piv != i:
      for col in i ..< 6:
        let tmp = a[i][col]
        a[i][col] = a[piv][col]
        a[piv][col] = tmp
      det = -det
    let diag = a[i][i]
    det *= diag
    for r in (i + 1) ..< 6:
      let factor = a[r][i] / diag
      for col in i ..< 6:
        a[r][col] -= factor * a[i][col]
  if det <= 0.0: 0.0 else: c_sqrt(det)

proc forwardKinematicsDh*(
  links: openArray[DhLink],
  q: openArray[float64],
  mode: DhKind
): KinematicResult =
  var res: KinematicResult
  let n = len(links)
  var stack: array[MAX_DOF + 1, Se3]
  var kinds: array[MAX_DOF, JointKind]
  stack[0] = se3Identity()

  var t = se3Identity()
  var qIdx = 0
  for i in 0 ..< n:
    let l = links[i]
    var dVal = l.d
    var thVal = l.thetaOffset
    if l.kind == jkRevolute:
      thVal += q[qIdx]
      kinds[qIdx] = jkRevolute
      qIdx += 1
    elif l.kind == jkPrismatic:
      dVal += q[qIdx]
      kinds[qIdx] = jkPrismatic
      qIdx += 1

    # For modified DH, joint i axis is z_i (AFTER applying a_{i-1}, alpha_{i-1}, BEFORE theta_i/d_i, which share the z_i axis!)
    let stepT =
      if mode == dhStandard: se3FromDhStandard(l.a, l.alpha, dVal, thVal)
      else: se3FromDhModified(l.a, l.alpha, dVal, thVal)
    t = se3Mul(t, stepT)
    stack[i + 1] = t

  res.eePose = t
  res.eePos = se3Pos(t)
  res.eeQuat = se3ToQuat(t)
  res.dof = qIdx

  # Build 6 x dof geometric Jacobian
  var jCol = 0
  for i in 0 ..< n:
    if links[i].kind == jkFixed:
      continue
    let frame = if mode == dhStandard: stack[i] else: stack[i + 1]
    let zAxis = se3ZAxis(frame)
    let pJoint = se3Pos(frame)
    if links[i].kind == jkRevolute:
      let jv = cross(zAxis, sub(res.eePos, pJoint))
      res.jacobian[0][jCol] = jv.x
      res.jacobian[1][jCol] = jv.y
      res.jacobian[2][jCol] = jv.z
      res.jacobian[3][jCol] = zAxis.x
      res.jacobian[4][jCol] = zAxis.y
      res.jacobian[5][jCol] = zAxis.z
    else:
      res.jacobian[0][jCol] = zAxis.x
      res.jacobian[1][jCol] = zAxis.y
      res.jacobian[2][jCol] = zAxis.z
      res.jacobian[3][jCol] = 0.0
      res.jacobian[4][jCol] = 0.0
      res.jacobian[5][jCol] = 0.0
    jCol += 1

  res.manipulability = computeManipulability(res.jacobian, res.dof)
  res

proc forwardKinematicsUrdf*(
  joints: openArray[UrdfJoint],
  q: openArray[float64]
): KinematicResult =
  var res: KinematicResult
  let n = len(joints)
  var jointOrigins: array[MAX_DOF, Se3]
  var jointWorldAxes: array[MAX_DOF, Vec3]
  var jointTypes: array[MAX_DOF, JointKind]

  var t = se3Identity()
  var qIdx = 0
  for i in 0 ..< n:
    let j = joints[i]
    t = se3Mul(t, se3FromUrdfOrigin(j.xyz, j.rpy))
    if j.kind != jkFixed:
      jointOrigins[qIdx] = t
      jointWorldAxes[qIdx] = se3TransformVec(t, j.axis)
      jointTypes[qIdx] = j.kind
      if j.kind == jkRevolute:
        t = se3Mul(t, se3FromAxisAngle(j.axis, q[qIdx]))
      else:
        let delta = Vec3(x: j.axis.x * q[qIdx], y: j.axis.y * q[qIdx], z: j.axis.z * q[qIdx])
        t = se3Mul(t, se3FromTranslation(delta))
      qIdx += 1

  res.eePose = t
  res.eePos = se3Pos(t)
  res.eeQuat = se3ToQuat(t)
  res.dof = qIdx

  for col in 0 ..< qIdx:
    let ax = jointWorldAxes[col]
    let pJoint = se3Pos(jointOrigins[col])
    if jointTypes[col] == jkRevolute:
      let jv = cross(ax, sub(res.eePos, pJoint))
      res.jacobian[0][col] = jv.x
      res.jacobian[1][col] = jv.y
      res.jacobian[2][col] = jv.z
      res.jacobian[3][col] = ax.x
      res.jacobian[4][col] = ax.y
      res.jacobian[5][col] = ax.z
    else:
      res.jacobian[0][col] = ax.x
      res.jacobian[1][col] = ax.y
      res.jacobian[2][col] = ax.z
      res.jacobian[3][col] = 0.0
      res.jacobian[4][col] = 0.0
      res.jacobian[5][col] = 0.0

  res.manipulability = computeManipulability(res.jacobian, res.dof)
  res
