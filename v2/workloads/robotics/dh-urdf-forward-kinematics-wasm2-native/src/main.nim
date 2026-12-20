import kinematics

proc glorp_heap_reset() {.importc.}
proc c_sin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc c_cos(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc c_fabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = (acc xor ((v shr (s * 8)) and 0xff'u64)) * 1099511628211'u64
  acc

proc quantize(v, scale: float64): uint64 {.inline.} =
  cast[uint64](int64(v * scale))

# 6-DOF UR5 standard Denavit-Hartenberg parameters (meters, radians)
proc makeUr5Dh(): array[6, DhLink] =
  [
    DhLink(a:  0.0,     alpha:  PI * 0.5, d: 0.089159, thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a: -0.42500, alpha:  0.0,      d: 0.0,      thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a: -0.39225, alpha:  0.0,      d: 0.0,      thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a:  0.0,     alpha:  PI * 0.5, d: 0.10915,  thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a:  0.0,     alpha: -PI * 0.5, d: 0.09465,  thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a:  0.0,     alpha:  0.0,      d: 0.0823,   thetaOffset: 0.0, kind: jkRevolute),
  ]

# 4-DOF SCARA RRP+R modified (Craig) DH chain with a prismatic Z quill
proc makeScaraCraigDh(): array[4, DhLink] =
  [
    DhLink(a: 0.0,  alpha: 0.0, d: 0.25, thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a: 0.35, alpha: 0.0, d: 0.0,  thetaOffset: 0.0, kind: jkRevolute),
    DhLink(a: 0.25, alpha: PI,  d: 0.10, thetaOffset: 0.0, kind: jkPrismatic),
    DhLink(a: 0.0,  alpha: 0.0, d: 0.05, thetaOffset: 0.0, kind: jkRevolute),
  ]

# 7-DOF KUKA-style URDF joint tree + fixed tool flange
proc makeKuka7Urdf(): array[8, UrdfJoint] =
  [
    UrdfJoint(xyz: v3(0.0, 0.0, 0.15), rpy: v3(0.0, 0.0, 0.0),      axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, 0.0, 0.19), rpy: v3(-PI*0.5, 0.0, 0.0),  axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, -0.21, 0.0),rpy: v3(PI*0.5, 0.0, 0.0),   axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, 0.0, 0.21), rpy: v3(PI*0.5, 0.0, 0.0),   axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, -0.20, 0.0),rpy: v3(-PI*0.5, 0.0, 0.0),  axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, 0.0, 0.20), rpy: v3(-PI*0.5, 0.0, 0.0),  axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, -0.12, 0.0),rpy: v3(PI*0.5, 0.0, 0.0),   axis: v3(0.0, 0.0, 1.0), kind: jkRevolute),
    UrdfJoint(xyz: v3(0.0, 0.0, 0.09), rpy: v3(0.0, 0.0, 0.35),     axis: v3(0.0, 0.0, 1.0), kind: jkFixed),
  ]

proc verifyKats(checksum: var uint64): uint32 =
  let ur5 = makeUr5Dh()
  let scara = makeScaraCraigDh()
  let kuka = makeKuka7Urdf()

  # KAT 1: UR5 zero configuration -> x = -0.425 - 0.39225 = -0.81725 m
  let qZero = [0.0'f64, 0.0, 0.0, 0.0, 0.0, 0.0]
  let rZero = forwardKinematicsDh(ur5, qZero, dhStandard)
  if c_fabs(rZero.eePos.x - (-0.81725)) > 1e-9:
    return 1

  # KAT 2: Analytical Jacobian J_v matches central finite differences on UR5
  var qTest = [0.35'f64, -0.82, 1.15, -0.45, 0.72, -0.30]
  let rTest = forwardKinematicsDh(ur5, qTest, dhStandard)
  let eps = 1e-6
  for col in 0 ..< 6:
    var qp = qTest; qp[col] += eps
    var qm = qTest; qm[col] -= eps
    let fp = forwardKinematicsDh(ur5, qp, dhStandard).eePos
    let fm = forwardKinematicsDh(ur5, qm, dhStandard).eePos
    let numDx = (fp.x - fm.x) / (2.0 * eps)
    let numDy = (fp.y - fm.y) / (2.0 * eps)
    let numDz = (fp.z - fm.z) / (2.0 * eps)
    if c_fabs(numDx - rTest.jacobian[0][col]) > 1e-7 or
       c_fabs(numDy - rTest.jacobian[1][col]) > 1e-7 or
       c_fabs(numDz - rTest.jacobian[2][col]) > 1e-7:
      return 2

  # KAT 3: Analytical Jacobian J_v matches central finite differences on URDF 7-DOF + fixed tool
  var q7 = [0.25'f64, 0.55, -0.40, 0.85, -0.20, 0.60, -0.35]
  let r7 = forwardKinematicsUrdf(kuka, q7)
  for col in 0 ..< 7:
    var qp = q7; qp[col] += eps
    var qm = q7; qm[col] -= eps
    let fp = forwardKinematicsUrdf(kuka, qp).eePos
    let fm = forwardKinematicsUrdf(kuka, qm).eePos
    if c_fabs((fp.x - fm.x) / (2.0 * eps) - r7.jacobian[0][col]) > 1e-7 or
       c_fabs((fp.y - fm.y) / (2.0 * eps) - r7.jacobian[1][col]) > 1e-7 or
       c_fabs((fp.z - fm.z) / (2.0 * eps) - r7.jacobian[2][col]) > 1e-7:
      return 3

  # KAT 4: Modified DH SCARA prismatic joint check
  var qS = [0.5'f64, -0.3, 0.12, 0.4]
  let rS = forwardKinematicsDh(scara, qS, dhModified)
  var qSp = qS; qSp[2] += eps
  let rSp = forwardKinematicsDh(scara, qSp, dhModified)
  if c_fabs((rSp.eePos.z - rS.eePos.z) / eps - rS.jacobian[2][2]) > 1e-7:
    return 4

  checksum = fnv1a64(checksum, quantize(rTest.manipulability, 1e6))
  checksum = fnv1a64(checksum, quantize(r7.manipulability, 1e6))
  checksum = fnv1a64(checksum, quantize(rS.eePos.z, 1e6))
  0

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  var checksum = 14695981039346656037'u64
  let katErr = verifyKats(checksum)
  if katErr != 0'u32:
    return 0xDEAD0000'u64 or uint64(katErr)

  let ur5 = makeUr5Dh()
  let scara = makeScaraCraigDh()
  let kuka = makeKuka7Urdf()

  # Evaluate 120 joint trajectory waypoints across all 3 kinematic chains
  for step in 0 ..< 120:
    let t = float64(step) * 0.05
    let q6 = [
      0.8 * c_sin(t * 0.7),
      -1.2 + 0.4 * c_cos(t * 0.9),
      1.1 + 0.5 * c_sin(t * 1.1),
      -0.6 + 0.3 * c_cos(t * 1.3),
      0.9 * c_sin(t * 0.8),
      t * 0.4
    ]
    let res6 = forwardKinematicsDh(ur5, q6, dhStandard)
    checksum = fnv1a64(checksum, quantize(res6.eePos.x, 1e5))
    checksum = fnv1a64(checksum, quantize(res6.eePos.y, 1e5))
    checksum = fnv1a64(checksum, quantize(res6.eePos.z, 1e5))
    checksum = fnv1a64(checksum, quantize(res6.eeQuat.w, 1e5))
    checksum = fnv1a64(checksum, quantize(res6.manipulability, 1e5))

    let q7 = [
      0.6 * c_cos(t * 0.6),
      0.5 * c_sin(t * 0.8),
      -0.4 * c_cos(t * 1.0),
      0.9 * c_sin(t * 0.7) + 0.5,
      0.3 * c_cos(t * 1.2),
      0.7 * c_sin(t * 0.9),
      t * 0.3
    ]
    let res7 = forwardKinematicsUrdf(kuka, q7)
    checksum = fnv1a64(checksum, quantize(res7.eePos.x, 1e5))
    checksum = fnv1a64(checksum, quantize(res7.eePos.z, 1e5))
    checksum = fnv1a64(checksum, quantize(res7.eeQuat.x, 1e5))
    checksum = fnv1a64(checksum, quantize(res7.manipulability, 1e5))

    let q4 = [0.7 * c_sin(t), -0.9 * c_cos(t * 1.2), 0.08 + 0.06 * c_sin(t * 2.0), t * 0.5]
    let res4 = forwardKinematicsDh(scara, q4, dhModified)
    checksum = fnv1a64(checksum, quantize(res4.eePos.x, 1e5))
    checksum = fnv1a64(checksum, quantize(res4.eePos.z, 1e5))

  result = checksum
