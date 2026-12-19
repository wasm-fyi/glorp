{.push checks: off.}
import math2d

const
  MAX_BODIES* = 160
  MAX_JOINTS* = 96
  MAX_SEGMENTS* = 24

  SHAPE_BOX* = 0'i32
  SHAPE_CIRCLE* = 1'i32

  JOINT_REVOLUTE* = 0'i32
  JOINT_WELD* = 1'i32
  JOINT_SPRING* = 2'i32

type
  TerrainSegment* = object
    ax*, ay*, bx*, by*: float32
    nx*, ny*: float32
    friction*: float32

  JointDef* = object
    kind*: int32
    bodyA*, bodyB*: int32
    localAnchorA*, localAnchorB*: Vec2
    refAngle*: float32
    restLength*: float32
    hertz*: float32
    dampingRatio*: float32
    motorSpeed*: float32
    maxMotorTorque*: float32
    # Warm-start accumulated impulses
    impX*, impY*, impAngle*: float32
    motorImp*: float32
    # Collision filter flag (whether linked bodies collide)
    collideConnected*: bool

  TgsWorld* = object
    count*: int32
    jointCount*: int32
    segCount*: int32

    # SoA rigid-body arrays (16-byte friendly for SIMD128 kernels)
    posX*: array[MAX_BODIES, float32]
    posY*: array[MAX_BODIES, float32]
    rotC*: array[MAX_BODIES, float32]
    rotS*: array[MAX_BODIES, float32]
    velX*: array[MAX_BODIES, float32]
    velY*: array[MAX_BODIES, float32]
    omega*: array[MAX_BODIES, float32]

    # TGS substep incremental displacement buffers
    deltaPosX*: array[MAX_BODIES, float32]
    deltaPosY*: array[MAX_BODIES, float32]
    deltaAngle*: array[MAX_BODIES, float32]

    invMass*: array[MAX_BODIES, float32]
    invI*: array[MAX_BODIES, float32]
    halfW*: array[MAX_BODIES, float32]
    halfH*: array[MAX_BODIES, float32]
    radius*: array[MAX_BODIES, float32]
    friction*: array[MAX_BODIES, float32]
    restitution*: array[MAX_BODIES, float32]
    shapeKind*: array[MAX_BODIES, int32]
    groupId*: array[MAX_BODIES, int32]

    aabbMinX*: array[MAX_BODIES, float32]
    aabbMinY*: array[MAX_BODIES, float32]
    aabbMaxX*: array[MAX_BODIES, float32]
    aabbMaxY*: array[MAX_BODIES, float32]

    joints*: array[MAX_JOINTS, JointDef]
    segments*: array[MAX_SEGMENTS, TerrainSegment]

    gravityX*, gravityY*: float32
    linDamping*, angDamping*: float32
    contactHertz*: float32
    contactDampingRatio*: float32

proc resetWorld*(w: var TgsWorld) =
  w.count = 0
  w.jointCount = 0
  w.segCount = 0
  w.gravityX = 0.0'f32
  w.gravityY = -9.81'f32
  w.linDamping = 0.02'f32
  w.angDamping = 0.03'f32
  w.contactHertz = 30.0'f32
  w.contactDampingRatio = 10.0'f32

  for i in 0..<MAX_BODIES:
    w.posX[i] = 0.0'f32
    w.posY[i] = 0.0'f32
    w.rotC[i] = 1.0'f32
    w.rotS[i] = 0.0'f32
    w.velX[i] = 0.0'f32
    w.velY[i] = 0.0'f32
    w.omega[i] = 0.0'f32
    w.deltaPosX[i] = 0.0'f32
    w.deltaPosY[i] = 0.0'f32
    w.deltaAngle[i] = 0.0'f32
    w.invMass[i] = 0.0'f32
    w.invI[i] = 0.0'f32
    w.halfW[i] = 0.5'f32
    w.halfH[i] = 0.5'f32
    w.radius[i] = 0.5'f32
    w.friction[i] = 0.6'f32
    w.restitution[i] = 0.05'f32
    w.shapeKind[i] = SHAPE_BOX
    w.groupId[i] = 0

proc addBox*(
  w: var TgsWorld,
  x, y, angle, hw, hh, mass: float32,
  friction: float32 = 0.6'f32,
  restitution: float32 = 0.05'f32,
  groupId: int32 = 0
): int32 =
  if w.count >= MAX_BODIES: return -1
  let id = w.count
  w.count += 1
  let r = rotFromAngle(angle)
  w.posX[id] = x
  w.posY[id] = y
  w.rotC[id] = r.c
  w.rotS[id] = r.s
  w.velX[id] = 0.0'f32
  w.velY[id] = 0.0'f32
  w.omega[id] = 0.0'f32
  w.halfW[id] = hw
  w.halfH[id] = hh
  w.radius[id] = 0.0'f32
  w.friction[id] = friction
  w.restitution[id] = restitution
  w.shapeKind[id] = SHAPE_BOX
  w.groupId[id] = groupId
  if mass > 0.0'f32:
    w.invMass[id] = 1.0'f32 / mass
    let inertia = (mass / 12.0'f32) * (4.0'f32 * hw * hw + 4.0'f32 * hh * hh)
    w.invI[id] = 1.0'f32 / inertia
  else:
    w.invMass[id] = 0.0'f32
    w.invI[id] = 0.0'f32
  return id

proc addCircle*(
  w: var TgsWorld,
  x, y, rad, mass: float32,
  friction: float32 = 0.7'f32,
  restitution: float32 = 0.1'f32,
  groupId: int32 = 0
): int32 =
  if w.count >= MAX_BODIES: return -1
  let id = w.count
  w.count += 1
  w.posX[id] = x
  w.posY[id] = y
  w.rotC[id] = 1.0'f32
  w.rotS[id] = 0.0'f32
  w.velX[id] = 0.0'f32
  w.velY[id] = 0.0'f32
  w.omega[id] = 0.0'f32
  w.halfW[id] = rad
  w.halfH[id] = rad
  w.radius[id] = rad
  w.friction[id] = friction
  w.restitution[id] = restitution
  w.shapeKind[id] = SHAPE_CIRCLE
  w.groupId[id] = groupId
  if mass > 0.0'f32:
    w.invMass[id] = 1.0'f32 / mass
    let inertia = 0.5'f32 * mass * rad * rad
    w.invI[id] = 1.0'f32 / inertia
  else:
    w.invMass[id] = 0.0'f32
    w.invI[id] = 0.0'f32
  return id

proc addTerrainSegment*(w: var TgsWorld, ax, ay, bx, by: float32, friction: float32 = 0.7'f32) =
  if w.segCount >= MAX_SEGMENTS: return
  let s = w.segCount
  w.segCount += 1
  let dx = bx - ax
  let dy = by - ay
  let l = sqrt32(dx * dx + dy * dy + 1e-12'f32)
  # Upward-pointing left normal for segment running left -> right
  w.segments[s] = TerrainSegment(
    ax: ax, ay: ay, bx: bx, by: by,
    nx: -dy / l, ny: dx / l,
    friction: friction
  )

proc addRevoluteJoint*(
  w: var TgsWorld,
  a, b: int32,
  worldAnchor: Vec2,
  hertz: float32 = 60.0'f32,
  dampingRatio: float32 = 1.0'f32,
  motorSpeed: float32 = 0.0'f32,
  maxMotorTorque: float32 = 0.0'f32
): int32 =
  if w.jointCount >= MAX_JOINTS: return -1
  let j = w.jointCount
  w.jointCount += 1
  let qa = Rot(c: w.rotC[a], s: w.rotS[a])
  let qb = Rot(c: w.rotC[b], s: w.rotS[b])
  w.joints[j] = JointDef(
    kind: JOINT_REVOLUTE,
    bodyA: a,
    bodyB: b,
    localAnchorA: rotInvMulV(qa, worldAnchor - v2(w.posX[a], w.posY[a])),
    localAnchorB: rotInvMulV(qb, worldAnchor - v2(w.posX[b], w.posY[b])),
    refAngle: rotRelAngle(qa, qb),
    restLength: 0.0'f32,
    hertz: hertz,
    dampingRatio: dampingRatio,
    motorSpeed: motorSpeed,
    maxMotorTorque: maxMotorTorque,
    impX: 0.0'f32, impY: 0.0'f32, impAngle: 0.0'f32, motorImp: 0.0'f32,
    collideConnected: false
  )
  return j

proc addWeldJoint*(
  w: var TgsWorld,
  a, b: int32,
  worldAnchor: Vec2,
  hertz: float32 = 25.0'f32,
  dampingRatio: float32 = 0.8'f32
): int32 =
  if w.jointCount >= MAX_JOINTS: return -1
  let j = w.jointCount
  w.jointCount += 1
  let qa = Rot(c: w.rotC[a], s: w.rotS[a])
  let qb = Rot(c: w.rotC[b], s: w.rotS[b])
  w.joints[j] = JointDef(
    kind: JOINT_WELD,
    bodyA: a,
    bodyB: b,
    localAnchorA: rotInvMulV(qa, worldAnchor - v2(w.posX[a], w.posY[a])),
    localAnchorB: rotInvMulV(qb, worldAnchor - v2(w.posX[b], w.posY[b])),
    refAngle: rotRelAngle(qa, qb),
    restLength: 0.0'f32,
    hertz: hertz,
    dampingRatio: dampingRatio,
    motorSpeed: 0.0'f32, maxMotorTorque: 0.0'f32,
    impX: 0.0'f32, impY: 0.0'f32, impAngle: 0.0'f32, motorImp: 0.0'f32,
    collideConnected: false
  )
  return j

proc addSpringJoint*(
  w: var TgsWorld,
  a, b: int32,
  worldA, worldB: Vec2,
  hertz: float32 = 6.0'f32,
  dampingRatio: float32 = 0.65'f32
): int32 =
  if w.jointCount >= MAX_JOINTS: return -1
  let j = w.jointCount
  w.jointCount += 1
  let qa = Rot(c: w.rotC[a], s: w.rotS[a])
  let qb = Rot(c: w.rotC[b], s: w.rotS[b])
  w.joints[j] = JointDef(
    kind: JOINT_SPRING,
    bodyA: a,
    bodyB: b,
    localAnchorA: rotInvMulV(qa, worldA - v2(w.posX[a], w.posY[a])),
    localAnchorB: rotInvMulV(qb, worldB - v2(w.posX[b], w.posY[b])),
    refAngle: 0.0'f32,
    restLength: len(worldB - worldA),
    hertz: hertz,
    dampingRatio: dampingRatio,
    motorSpeed: 0.0'f32, maxMotorTorque: 0.0'f32,
    impX: 0.0'f32, impY: 0.0'f32, impAngle: 0.0'f32, motorImp: 0.0'f32,
    collideConnected: false
  )
  return j
