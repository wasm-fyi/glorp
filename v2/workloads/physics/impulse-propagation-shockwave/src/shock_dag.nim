{.push checks: off.}
import math2d, rigid_world

const MAX_DAG_LAYERS* = 32

type
  ShockStats* = object
    maxLayer*: int32
    shockImpulses*: int32

# Multi-value helper returning (normalMass, tangentMass) for a contact point
proc computeContactMasses(w: RigidWorld, c: ContactPoint): (float32, float32) {.inline.} =
  let a = c.bodyA
  let b = c.bodyB
  let rA = c.pos - v2(w.posX[a], w.posY[a])
  let rB = c.pos - v2(w.posX[b], w.posY[b])
  let tang = v2(-c.normal.y, c.normal.x)

  let rAxN = cross(rA, c.normal)
  let rBxN = cross(rB, c.normal)
  let kn = w.invMass[a] + w.invMass[b] + rAxN * rAxN * w.invInertia[a] + rBxN * rBxN * w.invInertia[b]

  let rAxT = cross(rA, tang)
  let rBxT = cross(rB, tang)
  let kt = w.invMass[a] + w.invMass[b] + rAxT * rAxT * w.invInertia[a] + rBxT * rBxT * w.invInertia[b]

  let mn = if kn > 1e-12'f32: (1.0'f32 / kn) else: 0.0'f32
  let mt = if kt > 1e-12'f32: (1.0'f32 / kt) else: 0.0'f32
  (mn, mt)

proc solveSingleContactVelocity(
  w: var RigidWorld, c: var ContactPoint, slopBias: float32, invDt: float32, useBias: bool
) =
  let a = c.bodyA
  let b = c.bodyB
  if w.invMass[a] == 0.0'f32 and w.invMass[b] == 0.0'f32: return

  let rA = c.pos - v2(w.posX[a], w.posY[a])
  let rB = c.pos - v2(w.posX[b], w.posY[b])
  let tang = v2(-c.normal.y, c.normal.x)

  let (mn, mt) = computeContactMasses(w, c)

  # Tangential Coulomb friction impulse
  var vA = v2(w.velX[a], w.velY[a]) + crossSV(w.omega[a], rA)
  var vB = v2(w.velX[b], w.velY[b]) + crossSV(w.omega[b], rB)
  var relV = vB - vA
  let vt = dot(relV, tang)
  var djt = -vt * mt
  let maxJt = c.friction * c.jn
  let oldJt = c.jt
  c.jt = clampf(oldJt + djt, -maxJt, maxJt)
  djt = c.jt - oldJt

  let pt = tang * djt
  w.velX[a] -= pt.x * w.invMass[a]; w.velY[a] -= pt.y * w.invMass[a]
  w.omega[a] -= cross(rA, pt) * w.invInertia[a]
  w.velX[b] += pt.x * w.invMass[b]; w.velY[b] += pt.y * w.invMass[b]
  w.omega[b] += cross(rB, pt) * w.invInertia[b]

  # Normal impulse with optional Baumgarte positional stabilization
  vA = v2(w.velX[a], w.velY[a]) + crossSV(w.omega[a], rA)
  vB = v2(w.velX[b], w.velY[b]) + crossSV(w.omega[b], rB)
  relV = vB - vA
  let vn = dot(relV, c.normal)

  var bias = 0.0'f32
  if useBias and c.depth > slopBias:
    bias = 0.22'f32 * invDt * (c.depth - slopBias)

  var djn = -(vn - bias) * mn
  let oldJn = c.jn
  c.jn = maxf(0.0'f32, oldJn + djn)
  djn = c.jn - oldJn

  let pn = c.normal * djn
  w.velX[a] -= pn.x * w.invMass[a]; w.velY[a] -= pn.y * w.invMass[a]
  w.omega[a] -= cross(rA, pn) * w.invInertia[a]
  w.velX[b] += pn.x * w.invMass[b]; w.velY[b] += pn.y * w.invMass[b]
  w.omega[b] += cross(rB, pn) * w.invInertia[b]

# Build topological contact-height DAG from static bodies upward along supporting normals.
proc buildContactHeightDag*(w: var RigidWorld): int32 =
  var queue: array[MAX_BODIES, int32]
  var qHead: int32 = 0
  var qTail: int32 = 0

  for i in 0..<w.nBodies:
    if w.invMass[i] == 0.0'f32:
      w.layer[i] = 0
      queue[qTail] = i
      qTail += 1
    else:
      w.layer[i] = -1

  # BFS propagation along upward-supporting contacts (normal.y > 0.35 or < -0.35)
  while qHead < qTail:
    let u = queue[qHead]
    qHead += 1
    let nextL = w.layer[u] + 1
    if nextL >= MAX_DAG_LAYERS: continue

    for ci in 0..<w.nContacts:
      let c = w.contacts[ci]
      var child: int32 = -1
      if c.bodyA == u and c.normal.y > 0.35'f32:
        child = c.bodyB
      elif c.bodyB == u and c.normal.y < -0.35'f32:
        child = c.bodyA

      if child >= 0 and w.invMass[child] > 0.0'f32 and w.layer[child] < 0:
        w.layer[child] = nextL
        queue[qTail] = child
        qTail += 1

  var maxL: int32 = 0
  for i in 0..<w.nBodies:
    if w.layer[i] < 0:
      w.layer[i] = 1
    if w.layer[i] > maxL:
      maxL = w.layer[i]
  maxL

proc stepShockPropagation*(w: var RigidWorld, dt: float32, velIters: int32): ShockStats =
  let invDt = 1.0'f32 / dt

  # 1. Integrate gravity & damping via SIMD128
  shock_simd_integrate_vel(
    w.nBodies, -9.81'f32 * dt, 0.998'f32, 0.996'f32,
    addr w.invMass[0], addr w.velX[0], addr w.velY[0], addr w.omega[0]
  )

  # 2. Broadphase AABBs + 2D OBB SAT manifold generation
  detectAllContacts(w)

  # 3. Standard iterative PGS contact velocity solver pass
  for it in 0..<velIters:
    for ci in 0..<w.nContacts:
      solveSingleContactVelocity(w, w.contacts[ci], 0.002'f32, invDt, true)

  # 4. Guendelman Shock-Propagation Pass:
  #    Build contact-height DAG, then sweep upward layer-by-layer (0 -> maxLayer),
  #    temporarily freezing lower supporting bodies as infinite mass!
  let maxL = buildContactHeightDag(w)
  var shockCount: int32 = 0

  for lvl in 0..maxL:
    for pass in 0..<2:
      discard pass
      for ci in 0..<w.nContacts:
        let a = w.contacts[ci].bodyA
        let b = w.contacts[ci].bodyB
        let la = w.layer[a]
        let lb = w.layer[b]

        # Only propagate upward from a lower layer (== lvl) to an upper layer (> lvl)
        var lower: int32 = -1
        var upper: int32 = -1
        if la == lvl and lb > lvl:
          lower = a; upper = b
        elif lb == lvl and la > lvl:
          lower = b; upper = a

        if lower >= 0:
          let savedIm = w.invMass[lower]
          let savedIi = w.invInertia[lower]
          w.invMass[lower] = 0.0'f32
          w.invInertia[lower] = 0.0'f32

          # Reset accumulated impulse on shock pass so upper body settles cleanly onto frozen base
          if pass == 0:
            w.contacts[ci].jn = 0.0'f32
            w.contacts[ci].jt = 0.0'f32
          solveSingleContactVelocity(w, w.contacts[ci], 0.0005'f32, invDt, true)
          shockCount += 1

          w.invMass[lower] = savedIm
          w.invInertia[lower] = savedIi

  # 5. Position & orientation integration via SIMD128
  shock_simd_integrate_pos(
    w.nBodies, dt,
    addr w.invMass[0], addr w.velX[0], addr w.velY[0], addr w.omega[0],
    addr w.posX[0], addr w.posY[0], addr w.rotC[0], addr w.rotS[0]
  )

  # 6. Direct nonlinear positional shock projection (bottom-up) to eliminate residual overlap
  for lvl in 0..maxL:
    for ci in 0..<w.nContacts:
      let a = w.contacts[ci].bodyA
      let b = w.contacts[ci].bodyB
      let la = w.layer[a]
      let lb = w.layer[b]
      var lower: int32 = -1
      var upper: int32 = -1
      var sign: float32 = 1.0'f32
      if la == lvl and lb > lvl:
        lower = a; upper = b; sign = 1.0'f32
      elif lb == lvl and la > lvl:
        lower = b; upper = a; sign = -1.0'f32
      if lower >= 0 and w.contacts[ci].depth > 0.001'f32:
        let corr = (w.contacts[ci].depth - 0.001'f32) * 0.45'f32 * sign
        w.posX[upper] += w.contacts[ci].normal.x * corr
        w.posY[upper] += w.contacts[ci].normal.y * corr

  ShockStats(maxLayer: maxL, shockImpulses: shockCount)
