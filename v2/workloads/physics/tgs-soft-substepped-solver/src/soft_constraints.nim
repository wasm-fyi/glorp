{.push checks: off.}
import math2d, world, narrowphase

# Soft-constraint harmonic oscillator parameters (Erin Catto / Box2D v3 Soft-Step)
type
  Softness* = object
    biasRate*: float32
    massScale*: float32
    impulseScale*: float32

  ContactPointSolver* = object
    rA*, rB*: Vec2
    baseSep*: float32
    normalMass*: float32
    tangentMass*: float32
    normalImp*: float32
    tangentImp*: float32
    restitutionBias*: float32
    cacheSlot*: int32

  ContactSolverRow* = object
    bodyA*, bodyB*: int32
    normal*: Vec2
    friction*: float32
    soft*: Softness
    pointCount*: int32
    pts*: array[2, ContactPointSolver]

  JointSolverRow* = object
    jointIdx*: int32
    kind*: int32
    bodyA*, bodyB*: int32
    rA*, rB*: Vec2
    centerError0*: Vec2
    angleError0*: float32
    # Exact 2x2 effective mass inverse for stiff high-mass-ratio revolute/weld joints
    k00*, k01*, k11*: float32
    axialMass*: float32
    # Soft spring coefficients
    softLin*: Softness
    softAng*: Softness
    # Spring axis & rest length
    axis*: Vec2
    distErr0*: float32
    # Accumulated impulses
    impX*, impY*, impAngle*, motorImp*: float32

  ConstraintBuffer* = object
    contacts*: array[MAX_MANIFOLDS, ContactSolverRow]
    contactCount*: int32
    joints*: array[MAX_JOINTS, JointSolverRow]
    jointCount*: int32

proc makeSoftness*(hertz, dampingRatio, h: float32): Softness {.inline.} =
  if hertz <= 0.0'f32:
    return Softness(biasRate: 0.0'f32, massScale: 1.0'f32, impulseScale: 0.0'f32)
  let omega = TWO_PI32 * hertz
  let a1 = 2.0'f32 * dampingRatio + h * omega
  let a2 = h * omega * a1
  let a3 = 1.0'f32 / (1.0'f32 + a2)
  Softness(
    biasRate: omega / a1,
    massScale: a2 * a3,
    impulseScale: a3
  )

proc prepareConstraints*(
  cb: var ConstraintBuffer,
  w: TgsWorld,
  np: Narrowphase,
  h: float32
) =
  let contactSoft = makeSoftness(w.contactHertz, w.contactDampingRatio, h)
  cb.contactCount = np.manifoldCount

  for i in 0..<np.manifoldCount:
    let m = np.manifolds[i]
    let a = m.bodyA
    let b = m.bodyB
    let n = m.normal
    let t = v2(-n.y, n.x)

    let invMa = if a >= 0: w.invMass[a] else: 0.0'f32
    let invIa = if a >= 0: w.invI[a] else: 0.0'f32
    let invMb = if b >= 0: w.invMass[b] else: 0.0'f32
    let invIb = if b >= 0: w.invI[b] else: 0.0'f32

    let vA = if a >= 0: v2(w.velX[a], w.velY[a]) else: v2(0.0'f32, 0.0'f32)
    let wA = if a >= 0: w.omega[a] else: 0.0'f32
    let vB = if b >= 0: v2(w.velX[b], w.velY[b]) else: v2(0.0'f32, 0.0'f32)
    let wB = if b >= 0: w.omega[b] else: 0.0'f32

    cb.contacts[i].bodyA = a
    cb.contacts[i].bodyB = b
    cb.contacts[i].normal = n
    cb.contacts[i].friction = m.friction
    cb.contacts[i].soft = contactSoft
    cb.contacts[i].pointCount = m.pointCount

    for k in 0..<m.pointCount:
      let mp = m.pts[k]
      let rA = if a >= 0: mp.pos - v2(w.posX[a], w.posY[a]) else: v2(0.0'f32, 0.0'f32)
      let rB = if b >= 0: mp.pos - v2(w.posX[b], w.posY[b]) else: v2(0.0'f32, 0.0'f32)

      let rnA = cross(rA, n)
      let rnB = cross(rB, n)
      let kN = invMa + invMb + invIa * rnA * rnA + invIb * rnB * rnB

      let rtA = cross(rA, t)
      let rtB = cross(rB, t)
      let kT = invMa + invMb + invIa * rtA * rtA + invIb * rtB * rtB

      let rv = (vB + crossSV(wB, rB)) - (vA + crossSV(wA, rA))
      let vn = dot(rv, n)
      let bounce = if vn < -1.0'f32: -m.restitution * vn else: 0.0'f32

      let ws = np.cache[mp.cacheSlot]
      cb.contacts[i].pts[k] = ContactPointSolver(
        rA: rA, rB: rB,
        baseSep: mp.separation,
        normalMass: if kN > 1e-9'f32: 1.0'f32 / kN else: 0.0'f32,
        tangentMass: if kT > 1e-9'f32: 1.0'f32 / kT else: 0.0'f32,
        normalImp: max32(ws.normalImp, 0.0'f32),
        tangentImp: ws.tangentImp,
        restitutionBias: bounce,
        cacheSlot: mp.cacheSlot
      )

  # Prepare Soft Joints (Revolute, Weld, Spring)
  cb.jointCount = w.jointCount
  for j in 0..<w.jointCount:
    let jd = w.joints[j]
    let a = jd.bodyA
    let b = jd.bodyB
    let qa = Rot(c: w.rotC[a], s: w.rotS[a])
    let qb = Rot(c: w.rotC[b], s: w.rotS[b])
    let rA = rotMulV(qa, jd.localAnchorA)
    let rB = rotMulV(qb, jd.localAnchorB)
    let pA = v2(w.posX[a], w.posY[a]) + rA
    let pB = v2(w.posX[b], w.posY[b]) + rB
    let cErr = pB - pA

    let invMa = w.invMass[a]
    let invIa = w.invI[a]
    let invMb = w.invMass[b]
    let invIb = w.invI[b]

    # Exact 2x2 inverse effective mass K = [k00 k01; k01 k11]
    let m00 = invMa + invMb + invIa * rA.y * rA.y + invIb * rB.y * rB.y
    let m01 = -invIa * rA.x * rA.y - invIb * rB.x * rB.y
    let m11 = invMa + invMb + invIa * rA.x * rA.x + invIb * rB.x * rB.x
    let det = m00 * m11 - m01 * m01
    let invDet = if abs32(det) > 1e-10'f32: 1.0'f32 / det else: 0.0'f32

    let angSum = invIa + invIb
    let axMass = if angSum > 1e-10'f32: 1.0'f32 / angSum else: 0.0'f32

    let dLen = len(cErr)
    let axis = if dLen > 1e-6'f32: cErr * (1.0'f32 / dLen) else: v2(0.0'f32, 1.0'f32)
    let raCross = cross(rA, axis)
    let rbCross = cross(rB, axis)
    let springK = invMa + invMb + invIa * raCross * raCross + invIb * rbCross * rbCross

    cb.joints[j] = JointSolverRow(
      jointIdx: j,
      kind: jd.kind,
      bodyA: a,
      bodyB: b,
      rA: rA, rB: rB,
      centerError0: cErr,
      angleError0: rotRelAngle(qa, qb) - jd.refAngle,
      k00: if jd.kind == JOINT_SPRING: (if springK > 1e-9'f32: 1.0'f32 / springK else: 0.0'f32) else: m11 * invDet,
      k01: -m01 * invDet,
      k11: m00 * invDet,
      axialMass: axMass,
      softLin: makeSoftness(jd.hertz, jd.dampingRatio, h),
      softAng: makeSoftness(jd.hertz * 0.85'f32, jd.dampingRatio, h),
      axis: axis,
      distErr0: dLen - jd.restLength,
      impX: jd.impX,
      impY: jd.impY,
      impAngle: jd.impAngle,
      motorImp: jd.motorImp
    )

proc warmStartSubstep*(cb: var ConstraintBuffer, w: var TgsWorld, factor: float32) =
  for i in 0..<cb.contactCount:
    let a = cb.contacts[i].bodyA
    let b = cb.contacts[i].bodyB
    let n = cb.contacts[i].normal
    let t = v2(-n.y, n.x)
    for k in 0..<cb.contacts[i].pointCount:
      let nImp = cb.contacts[i].pts[k].normalImp * factor
      let tImp = cb.contacts[i].pts[k].tangentImp * factor
      cb.contacts[i].pts[k].normalImp = nImp
      cb.contacts[i].pts[k].tangentImp = tImp
      let P = n * nImp + t * tImp
      if a >= 0 and w.invMass[a] > 0.0'f32:
        w.velX[a] -= P.x * w.invMass[a]
        w.velY[a] -= P.y * w.invMass[a]
        w.omega[a] -= cross(cb.contacts[i].pts[k].rA, P) * w.invI[a]
      if b >= 0 and w.invMass[b] > 0.0'f32:
        w.velX[b] += P.x * w.invMass[b]
        w.velY[b] += P.y * w.invMass[b]
        w.omega[b] += cross(cb.contacts[i].pts[k].rB, P) * w.invI[b]

  for j in 0..<cb.jointCount:
    let a = cb.joints[j].bodyA
    let b = cb.joints[j].bodyB
    let ix = cb.joints[j].impX * factor
    let iy = cb.joints[j].impY * factor
    let ia = cb.joints[j].impAngle * factor
    let im = cb.joints[j].motorImp * factor
    cb.joints[j].impX = ix
    cb.joints[j].impY = iy
    cb.joints[j].impAngle = ia
    cb.joints[j].motorImp = im
    let P = if cb.joints[j].kind == JOINT_SPRING: cb.joints[j].axis * ix else: v2(ix, iy)
    let tau = ia + im
    if w.invMass[a] > 0.0'f32:
      w.velX[a] -= P.x * w.invMass[a]
      w.velY[a] -= P.y * w.invMass[a]
      w.omega[a] -= (cross(cb.joints[j].rA, P) + tau) * w.invI[a]
    if w.invMass[b] > 0.0'f32:
      w.velX[b] += P.x * w.invMass[b]
      w.velY[b] += P.y * w.invMass[b]
      w.omega[b] += (cross(cb.joints[j].rB, P) + tau) * w.invI[b]

proc solveContactsSubstep*(cb: var ConstraintBuffer, w: var TgsWorld, h: float32, useBias: bool) =
  let invH = 1.0'f32 / h
  let maxSpecBias = 4.0'f32 # cap speculative push-out velocity

  for i in 0..<cb.contactCount:
    let a = cb.contacts[i].bodyA
    let b = cb.contacts[i].bodyB
    let n = cb.contacts[i].normal
    let t = v2(-n.y, n.x)
    let mu = cb.contacts[i].friction
    let soft = cb.contacts[i].soft

    let invMa = if a >= 0: w.invMass[a] else: 0.0'f32
    let invIa = if a >= 0: w.invI[a] else: 0.0'f32
    let invMb = if b >= 0: w.invMass[b] else: 0.0'f32
    let invIb = if b >= 0: w.invI[b] else: 0.0'f32

    var vA = if a >= 0: v2(w.velX[a], w.velY[a]) else: v2(0.0'f32, 0.0'f32)
    var wA = if a >= 0: w.omega[a] else: 0.0'f32
    var vB = if b >= 0: v2(w.velX[b], w.velY[b]) else: v2(0.0'f32, 0.0'f32)
    var wB = if b >= 0: w.omega[b] else: 0.0'f32

    let dPosA = if a >= 0: v2(w.deltaPosX[a], w.deltaPosY[a]) else: v2(0.0'f32, 0.0'f32)
    let dAngA = if a >= 0: w.deltaAngle[a] else: 0.0'f32
    let dPosB = if b >= 0: v2(w.deltaPosX[b], w.deltaPosY[b]) else: v2(0.0'f32, 0.0'f32)
    let dAngB = if b >= 0: w.deltaAngle[b] else: 0.0'f32

    let pCount = cb.contacts[i].pointCount

    # 1. Normal impulse solve with TGS substep separation update + soft spring bias
    for k in 0..<pCount:
      let rA = cb.contacts[i].pts[k].rA
      let rB = cb.contacts[i].pts[k].rB
      var bias = 0.0'f32
      var massScale = 1.0'f32
      var impScale = 0.0'f32

      if useBias:
        # Linearized separation updated from accumulated substep displacements!
        let dp = (dPosB + crossSV(dAngB, rB)) - (dPosA + crossSV(dAngA, rA))
        let sep = cb.contacts[i].pts[k].baseSep + dot(dp, n)
        if sep > 0.0'f32:
          # Speculative contact: prevent tunneling in next substep
          bias = sep * invH
        else:
          bias = max32(soft.biasRate * sep, -maxSpecBias)
          massScale = soft.massScale
          impScale = soft.impulseScale
        let rb = cb.contacts[i].pts[k].restitutionBias
        if rb > -bias:
          bias = -rb

      let rv = (vB + crossSV(wB, rB)) - (vA + crossSV(wA, rA))
      let vn = dot(rv, n)
      let oldImp = cb.contacts[i].pts[k].normalImp
      let rawDelta = -cb.contacts[i].pts[k].normalMass * massScale * (vn + bias) - impScale * oldImp
      let newImp = max32(oldImp + rawDelta, 0.0'f32)
      let deltaImp = newImp - oldImp
      cb.contacts[i].pts[k].normalImp = newImp

      let P = n * deltaImp
      vA = vA - P * invMa
      wA -= cross(rA, P) * invIa
      vB = vB + P * invMb
      wB += cross(rB, P) * invIb

    # 2. Tangent friction solve (Coulomb cone clamped to +/- mu * normalImp)
    for k in 0..<pCount:
      let rA = cb.contacts[i].pts[k].rA
      let rB = cb.contacts[i].pts[k].rB
      let rv = (vB + crossSV(wB, rB)) - (vA + crossSV(wA, rA))
      let vt = dot(rv, t)
      let oldImp = cb.contacts[i].pts[k].tangentImp
      let maxF = mu * cb.contacts[i].pts[k].normalImp
      let newImp = clamp32(oldImp - cb.contacts[i].pts[k].tangentMass * vt, -maxF, maxF)
      let deltaImp = newImp - oldImp
      cb.contacts[i].pts[k].tangentImp = newImp

      let P = t * deltaImp
      vA = vA - P * invMa
      wA -= cross(rA, P) * invIa
      vB = vB + P * invMb
      wB += cross(rB, P) * invIb

    if a >= 0:
      w.velX[a] = vA.x; w.velY[a] = vA.y; w.omega[a] = wA
    if b >= 0:
      w.velX[b] = vB.x; w.velY[b] = vB.y; w.omega[b] = wB

proc solveJointsSubstep*(cb: var ConstraintBuffer, w: var TgsWorld, h: float32, useBias: bool) =
  for j in 0..<cb.jointCount:
    let kind = cb.joints[j].kind
    let a = cb.joints[j].bodyA
    let b = cb.joints[j].bodyB
    let rA = cb.joints[j].rA
    let rB = cb.joints[j].rB

    let invMa = w.invMass[a]
    let invIa = w.invI[a]
    let invMb = w.invMass[b]
    let invIb = w.invI[b]

    var vA = v2(w.velX[a], w.velY[a])
    var wA = w.omega[a]
    var vB = v2(w.velX[b], w.velY[b])
    var wB = w.omega[b]

    let dPosA = v2(w.deltaPosX[a], w.deltaPosY[a])
    let dAngA = w.deltaAngle[a]
    let dPosB = v2(w.deltaPosX[b], w.deltaPosY[b])
    let dAngB = w.deltaAngle[b]

    if kind == JOINT_REVOLUTE or kind == JOINT_WELD:
      # Optional angular motor on Revolute joint
      if kind == JOINT_REVOLUTE:
        let jd = w.joints[cb.joints[j].jointIdx]
        if jd.maxMotorTorque > 0.0'f32:
          let cdot = (wB - wA) - jd.motorSpeed
          let oldM = cb.joints[j].motorImp
          let maxImp = jd.maxMotorTorque * h
          let newM = clamp32(oldM - cb.joints[j].axialMass * cdot, -maxImp, maxImp)
          let dM = newM - oldM
          cb.joints[j].motorImp = newM
          wA -= invIa * dM
          wB += invIb * dM

      # Soft angular constraint on Weld joint
      if kind == JOINT_WELD:
        let softA = cb.joints[j].softAng
        var biasA = 0.0'f32
        var mScaleA = 1.0'f32
        var iScaleA = 0.0'f32
        if useBias:
          let curAngErr = cb.joints[j].angleError0 + (dAngB - dAngA)
          biasA = softA.biasRate * curAngErr
          mScaleA = softA.massScale
          iScaleA = softA.impulseScale
        let cdotA = wB - wA
        let dAngImp = -cb.joints[j].axialMass * mScaleA * (cdotA + biasA) - iScaleA * cb.joints[j].impAngle
        cb.joints[j].impAngle += dAngImp
        wA -= invIa * dAngImp
        wB += invIb * dAngImp

      # 2x2 Block Point-to-Point Constraint (high-mass-ratio stiff solve!)
      let softL = cb.joints[j].softLin
      var bias = v2(0.0'f32, 0.0'f32)
      var mScale = 1.0'f32
      var iScale = 0.0'f32
      if useBias:
        let curErr = cb.joints[j].centerError0 + (dPosB + crossSV(dAngB, rB)) - (dPosA + crossSV(dAngA, rA))
        bias = curErr * softL.biasRate
        mScale = softL.massScale
        iScale = softL.impulseScale

      let cdot = (vB + crossSV(wB, rB)) - (vA + crossSV(wA, rA))
      let rhsX = -(cdot.x + bias.x)
      let rhsY = -(cdot.y + bias.y)
      let dIx = mScale * (cb.joints[j].k00 * rhsX + cb.joints[j].k01 * rhsY) - iScale * cb.joints[j].impX
      let dIy = mScale * (cb.joints[j].k01 * rhsX + cb.joints[j].k11 * rhsY) - iScale * cb.joints[j].impY
      cb.joints[j].impX += dIx
      cb.joints[j].impY += dIy

      let P = v2(dIx, dIy)
      vA = vA - P * invMa
      wA -= cross(rA, P) * invIa
      vB = vB + P * invMb
      wB += cross(rB, P) * invIb

    elif kind == JOINT_SPRING:
      let axis = cb.joints[j].axis
      let softL = cb.joints[j].softLin
      var bias = 0.0'f32
      var mScale = 1.0'f32
      var iScale = 0.0'f32
      if useBias:
        let dDisp = (dPosB + crossSV(dAngB, rB)) - (dPosA + crossSV(dAngA, rA))
        let err = cb.joints[j].distErr0 + dot(dDisp, axis)
        bias = softL.biasRate * err
        mScale = softL.massScale
        iScale = softL.impulseScale

      let rv = (vB + crossSV(wB, rB)) - (vA + crossSV(wA, rA))
      let cdot = dot(rv, axis)
      let dImp = -cb.joints[j].k00 * mScale * (cdot + bias) - iScale * cb.joints[j].impX
      cb.joints[j].impX += dImp

      let P = axis * dImp
      vA = vA - P * invMa
      wA -= cross(rA, P) * invIa
      vB = vB + P * invMb
      wB += cross(rB, P) * invIb

    w.velX[a] = vA.x; w.velY[a] = vA.y; w.omega[a] = wA
    w.velX[b] = vB.x; w.velY[b] = vB.y; w.omega[b] = wB

proc storeWarmStart*(cb: ConstraintBuffer, w: var TgsWorld, np: var Narrowphase): float32 =
  var totalImp = 0.0'f32
  for i in 0..<cb.contactCount:
    let pc = cb.contacts[i].pointCount
    for k in 0..<pc:
      let pt = cb.contacts[i].pts[k]
      np.cache[pt.cacheSlot].normalImp = pt.normalImp
      np.cache[pt.cacheSlot].tangentImp = pt.tangentImp
      totalImp += abs32(pt.normalImp) + abs32(pt.tangentImp)

  for j in 0..<cb.jointCount:
    let idx = cb.joints[j].jointIdx
    w.joints[idx].impX = cb.joints[j].impX
    w.joints[idx].impY = cb.joints[j].impY
    w.joints[idx].impAngle = cb.joints[j].impAngle
    w.joints[idx].motorImp = cb.joints[j].motorImp
    totalImp += abs32(cb.joints[j].impX) + abs32(cb.joints[j].impY) + abs32(cb.joints[j].impAngle)

  return totalImp
