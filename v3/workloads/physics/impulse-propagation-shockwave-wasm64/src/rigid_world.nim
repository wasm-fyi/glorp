{.push checks: off.}
import math2d

const
  MAX_BODIES* = 96
  MAX_CONTACTS* = 512

type
  ContactPoint* = object
    bodyA*, bodyB*: int32
    pos*: Vec2
    normal*: Vec2     # From A toward B
    depth*: float32
    jn*, jt*: float32 # Accumulated normal & tangential impulses (warm-start)
    friction*: float32
    restitution*: float32

  RigidWorld* = object
    nBodies*: int32
    nContacts*: int32
    posX*, posY*: array[MAX_BODIES, float32]
    velX*, velY*: array[MAX_BODIES, float32]
    omega*: array[MAX_BODIES, float32]
    rotC*, rotS*: array[MAX_BODIES, float32]
    halfW*, halfH*: array[MAX_BODIES, float32]
    invMass*: array[MAX_BODIES, float32]
    invInertia*: array[MAX_BODIES, float32]
    friction*: array[MAX_BODIES, float32]
    restitution*: array[MAX_BODIES, float32]

    minX*, minY*, maxX*, maxY*: array[MAX_BODIES, float32]
    layer*: array[MAX_BODIES, int32]

    contacts*: array[MAX_CONTACTS, ContactPoint]

{.compile: "simd_ops.c".}

proc shock_simd_integrate_vel*(
  count: int32, gy_dt, lin_damp, ang_damp: float32,
  inv_mass, vel_x, vel_y, omega: ptr float32
) {.importc: "shock_simd_integrate_vel", header: "simd_ops.h".}

proc shock_simd_integrate_pos*(
  count: int32, dt: float32,
  inv_mass, vel_x, vel_y, omega, pos_x, pos_y, rot_c, rot_s: ptr float32
) {.importc: "shock_simd_integrate_pos", header: "simd_ops.h".}

proc shock_simd_compute_aabbs*(
  count: int32,
  pos_x, pos_y, rot_c, rot_s, half_w, half_h,
  min_x, min_y, max_x, max_y: ptr float32
) {.importc: "shock_simd_compute_aabbs", header: "simd_ops.h".}

proc resetWorld*(w: var RigidWorld) =
  w.nBodies = 0
  w.nContacts = 0
  for i in 0..<MAX_BODIES:
    w.invMass[i] = 0.0'f32
    w.invInertia[i] = 0.0'f32
    w.layer[i] = 0

proc addBox*(
  w: var RigidWorld,
  px, py, angle, hw, hh, density, fric, rest: float32
): int32 =
  let id = w.nBodies
  if id >= MAX_BODIES: return -1
  w.nBodies = id + 1
  let r = rotFromAngle(angle)
  w.posX[id] = px
  w.posY[id] = py
  w.velX[id] = 0.0'f32
  w.velY[id] = 0.0'f32
  w.omega[id] = 0.0'f32
  w.rotC[id] = r.c
  w.rotS[id] = r.s
  w.halfW[id] = hw
  w.halfH[id] = hh
  w.friction[id] = fric
  w.restitution[id] = rest
  if density <= 0.0'f32:
    w.invMass[id] = 0.0'f32
    w.invInertia[id] = 0.0'f32
  else:
    let area = 4.0'f32 * hw * hh
    let mass = area * density
    let inertia = mass * (hw * hw + hh * hh) / 3.0'f32
    w.invMass[id] = 1.0'f32 / mass
    w.invInertia[id] = 1.0'f32 / inertia
  id

proc clipSegmentToLine(
  vIn: array[2, Vec2], normal: Vec2, offset: float32, vOut: var array[2, Vec2]
): int32 =
  var nOut: int32 = 0
  let d0 = dot(normal, vIn[0]) - offset
  let d1 = dot(normal, vIn[1]) - offset
  if d0 <= 0.0'f32:
    vOut[nOut] = vIn[0]
    nOut += 1
  if d1 <= 0.0'f32:
    vOut[nOut] = vIn[1]
    nOut += 1
  if d0 * d1 < 0.0'f32:
    let t = d0 / (d0 - d1)
    vOut[nOut] = vIn[0] + (vIn[1] - vIn[0]) * t
    nOut += 1
  nOut

proc computeIncidentEdge(
  pos: Vec2, rot: Rot, hw, hh: float32, normal: Vec2, outVerts: var array[2, Vec2]
) =
  let nLocal = rotInvMulV(rot, normal)
  let ax = absf(nLocal.x)
  let ay = absf(nLocal.y)
  var v0, v1: Vec2
  if ax > ay:
    if nLocal.x > 0.0'f32:
      v0 = v2(hw, -hh); v1 = v2(hw, hh)
    else:
      v0 = v2(-hw, hh); v1 = v2(-hw, -hh)
  else:
    if nLocal.y > 0.0'f32:
      v0 = v2(hw, hh); v1 = v2(-hw, hh)
    else:
      v0 = v2(-hw, -hh); v1 = v2(hw, -hh)
  outVerts[0] = pos + rotMulV(rot, v0)
  outVerts[1] = pos + rotMulV(rot, v1)

# 2D SAT + 2-point Sutherland-Hodgman OBB-OBB manifold generator
proc collideBoxBox*(w: var RigidWorld, a, b: int32) =
  let posA = v2(w.posX[a], w.posY[a])
  let posB = v2(w.posX[b], w.posY[b])
  let rotA = Rot(c: w.rotC[a], s: w.rotS[a])
  let rotB = Rot(c: w.rotC[b], s: w.rotS[b])
  let ha = v2(w.halfW[a], w.halfH[a])
  let hb = v2(w.halfW[b], w.halfH[b])

  let dWorld = posB - posA
  let dA = rotInvMulV(rotA, dWorld)
  let dB = rotInvMulV(rotB, dWorld)

  # Relative rotation matrix |C| = |R_A^T * R_B|
  let c00 = rotA.c * rotB.c + rotA.s * rotB.s
  let c01 = -rotA.c * rotB.s + rotA.s * rotB.c
  let c10 = -rotA.s * rotB.c + rotA.c * rotB.s
  let c11 = rotA.s * rotB.s + rotA.c * rotB.c

  let a00 = absf(c00); let a01 = absf(c01)
  let a10 = absf(c10); let a11 = absf(c11)

  # Face axes of A
  let fAx = absf(dA.x) - (ha.x + a00 * hb.x + a01 * hb.y)
  if fAx > 0.01'f32: return
  let fAy = absf(dA.y) - (ha.y + a10 * hb.x + a11 * hb.y)
  if fAy > 0.01'f32: return

  # Face axes of B
  let fBx = absf(dB.x) - (hb.x + a00 * ha.x + a10 * ha.y)
  if fBx > 0.01'f32: return
  let fBy = absf(dB.y) - (hb.y + a01 * ha.x + a11 * ha.y)
  if fBy > 0.01'f32: return

  # Choose minimum penetration axis (with slight bias toward face A to avoid flicker)
  var bestAxis = 0
  var bestPen = fAx
  if fAy > bestPen + 0.0005'f32:
    bestPen = fAy; bestAxis = 1
  if fBx > bestPen + 0.0005'f32:
    bestPen = fBx; bestAxis = 2
  if fBy > bestPen + 0.0005'f32:
    bestPen = fBy; bestAxis = 3

  var normal: Vec2
  var refIdx, incIdx: int32
  var refPos, incPos: Vec2
  var refRot, incRot: Rot
  var refH, incH: Vec2

  if bestAxis == 0:
    normal = rotMulV(rotA, v2(if dA.x >= 0.0'f32: 1.0'f32 else: -1.0'f32, 0.0'f32))
    refIdx = a; incIdx = b
  elif bestAxis == 1:
    normal = rotMulV(rotA, v2(0.0'f32, if dA.y >= 0.0'f32: 1.0'f32 else: -1.0'f32))
    refIdx = a; incIdx = b
  elif bestAxis == 2:
    normal = rotMulV(rotB, v2(if dB.x >= 0.0'f32: 1.0'f32 else: -1.0'f32, 0.0'f32))
    refIdx = b; incIdx = a
  else:
    normal = rotMulV(rotB, v2(0.0'f32, if dB.y >= 0.0'f32: 1.0'f32 else: -1.0'f32))
    refIdx = b; incIdx = a

  # Keep normal oriented from A toward B
  var frontNormal = normal
  if refIdx == b:
    frontNormal = -normal

  refPos = v2(w.posX[refIdx], w.posY[refIdx])
  refRot = Rot(c: w.rotC[refIdx], s: w.rotS[refIdx])
  refH   = v2(w.halfW[refIdx], w.halfH[refIdx])

  incPos = v2(w.posX[incIdx], w.posY[incIdx])
  incRot = Rot(c: w.rotC[incIdx], s: w.rotS[incIdx])
  incH   = v2(w.halfW[incIdx], w.halfH[incIdx])

  # Outward normal of reference face
  let refNormal = if refIdx == a: frontNormal else: -frontNormal
  var incEdge: array[2, Vec2]
  computeIncidentEdge(incPos, incRot, incH.x, incH.y, -refNormal, incEdge)

  # Side planes of reference face
  let nLocal = rotInvMulV(refRot, refNormal)
  var sideDir: Vec2
  var refHalfAlong, refFaceDist: float32
  if absf(nLocal.x) > absf(nLocal.y):
    sideDir = rotMulV(refRot, v2(0.0'f32, 1.0'f32))
    refHalfAlong = refH.y
    refFaceDist = dot(refPos, refNormal) + refH.x
  else:
    sideDir = rotMulV(refRot, v2(1.0'f32, 0.0'f32))
    refHalfAlong = refH.x
    refFaceDist = dot(refPos, refNormal) + refH.y

  let sideCenter = dot(refPos, sideDir)
  var clip1, clip2: array[2, Vec2]
  if clipSegmentToLine(incEdge,  sideDir,  sideCenter + refHalfAlong, clip1) < 2: return
  if clipSegmentToLine(clip1,   -sideDir, -sideCenter + refHalfAlong, clip2) < 2: return

  let fric = sqrtf(w.friction[a] * w.friction[b])
  let rest = maxf(w.restitution[a], w.restitution[b])

  for k in 0..<2:
    let sep = dot(clip2[k], refNormal) - refFaceDist
    if sep <= 0.005'f32 and w.nContacts < MAX_CONTACTS:
      let depth = maxf(0.0'f32, -sep)
      w.contacts[w.nContacts] = ContactPoint(
        bodyA: a,
        bodyB: b,
        pos: clip2[k],
        normal: frontNormal,
        depth: depth,
        jn: 0.0'f32,
        jt: 0.0'f32,
        friction: fric,
        restitution: rest
      )
      w.nContacts += 1

proc detectAllContacts*(w: var RigidWorld) =
  w.nContacts = 0
  if w.nBodies <= 1: return
  shock_simd_compute_aabbs(
    w.nBodies,
    addr w.posX[0], addr w.posY[0],
    addr w.rotC[0], addr w.rotS[0],
    addr w.halfW[0], addr w.halfH[0],
    addr w.minX[0], addr w.minY[0],
    addr w.maxX[0], addr w.maxY[0]
  )
  for i in 0..<w.nBodies:
    for j in (i + 1)..<w.nBodies:
      if w.invMass[i] == 0.0'f32 and w.invMass[j] == 0.0'f32: continue
      if w.maxX[i] < w.minX[j] or w.minX[i] > w.maxX[j]: continue
      if w.maxY[i] < w.minY[j] or w.minY[i] > w.maxY[j]: continue
      collideBoxBox(w, i, j)
