import std/math

const
  MaxBodies* = 32
  MaxContacts* = 128

type
  Body* = object
    x*, y*, angle*: float64
    vx*, vy*, omega*: float64
    pvx*, pvy*, pomega*: float64
    invMass*, invInertia*: float64
    halfW*, halfH*: float64
    friction*, restitution*: float64

  Contact* = object
    a*, b*: int32
    px*, py*: float64
    nx*, ny*: float64
    penetration*: float64
    normalImpulse*: float64
    tangentImpulse*: float64
    pseudoImpulse*: float64

  World* = object
    bodies*: array[MaxBodies, Body]
    numBodies*: int32
    contacts*: array[MaxContacts, Contact]
    numContacts*: int32
    gravity*: float64
    baumgarte*: float64
    slop*: float64

proc initBox*(w, h, density, restitution, friction, x, y: float64): Body =
  let mass = if density > 0.0: (2.0 * w) * (2.0 * h) * density else: 0.0
  result.x = x
  result.y = y
  result.angle = 0.0
  result.vx = 0.0
  result.vy = 0.0
  result.omega = 0.0
  result.pvx = 0.0
  result.pvy = 0.0
  result.pomega = 0.0
  result.halfW = w
  result.halfH = h
  result.restitution = restitution
  result.friction = friction
  if mass > 0.0:
    result.invMass = 1.0 / mass
    let inertia = (mass / 12.0) * ((2.0 * w) * (2.0 * w) + (2.0 * h) * (2.0 * h))
    result.invInertia = 1.0 / inertia
  else:
    result.invMass = 0.0
    result.invInertia = 0.0

proc addBody*(w: var World, b: Body): int32 =
  let idx = w.numBodies
  w.bodies[idx] = b
  w.numBodies += 1
  result = idx

proc pushContact(w: var World, a, b: int32, px, py, nx, ny, pen: float64) =
  if w.numContacts >= MaxContacts:
    return
  w.contacts[w.numContacts] = Contact(
    a: a, b: b,
    px: px, py: py,
    nx: nx, ny: ny,
    penetration: pen,
    normalImpulse: 0.0,
    tangentImpulse: 0.0,
    pseudoImpulse: 0.0
  )
  w.numContacts += 1

proc boxCorners(b: Body): array[4, tuple[x, y: float64]] =
  let c = cos(b.angle)
  let s = sin(b.angle)
  let dx = [ -b.halfW,  b.halfW, b.halfW, -b.halfW ]
  let dy = [ -b.halfH, -b.halfH, b.halfH,  b.halfH ]
  for i in 0 .. 3:
    result[i] = (
      x: b.x + c * dx[i] - s * dy[i],
      y: b.y + s * dx[i] + c * dy[i]
    )

proc generateContacts*(w: var World) =
  w.numContacts = 0
  # Ground plane contacts (y = 0, normal pointing up (0, 1) from ground(a=-1) to box(b))
  for i in 0 ..< w.numBodies:
    if w.bodies[i].invMass == 0.0:
      continue
    let corners = boxCorners(w.bodies[i])
    for k in 0 .. 3:
      if corners[k].y < 0.0:
        w.pushContact(-1, i, corners[k].x, corners[k].y, 0.0, 1.0, -corners[k].y)

  # Box-vs-Box OBB separating axis / shallow overlap manifold
  for i in 0 ..< w.numBodies:
    for j in (i + 1) ..< w.numBodies:
      if w.bodies[i].invMass == 0.0 and w.bodies[j].invMass == 0.0:
        continue
      let a = w.bodies[i]
      let b = w.bodies[j]
      let ca = cos(a.angle); let sa = sin(a.angle)
      let cb = cos(b.angle); let sb = sin(b.angle)
      let dcx = b.x - a.x
      let dcy = b.y - a.y

      let axes = [
        (x: ca, y: sa), (x: -sa, y: ca),
        (x: cb, y: sb), (x: -sb, y: cb)
      ]
      var minOverlap = 1e30
      var bestNx = 0.0
      var bestNy = 1.0
      var separated = false

      for axIdx in 0 .. 3:
        let ax = axes[axIdx].x
        let ay = axes[axIdx].y
        let projA = abs(ca * ax + sa * ay) * a.halfW + abs(-sa * ax + ca * ay) * a.halfH
        let projB = abs(cb * ax + sb * ay) * b.halfW + abs(-sb * ax + cb * ay) * b.halfH
        let dist = dcx * ax + dcy * ay
        let overlap = (projA + projB) - abs(dist)
        if overlap <= 0.0:
          separated = true
          break
        if overlap < minOverlap:
          minOverlap = overlap
          if dist >= 0.0:
            bestNx = ax; bestNy = ay
          else:
            bestNx = -ax; bestNy = -ay

      if separated:
        continue

      # Pick deepest penetrating vertices from B into A and A into B
      let cornersB = boxCorners(b)
      var foundPoints = 0
      for k in 0 .. 3:
        let rx = cornersB[k].x - a.x
        let ry = cornersB[k].y - a.y
        let lx = ca * rx + sa * ry
        let ly = -sa * rx + ca * ry
        if abs(lx) <= a.halfW + 0.02 and abs(ly) <= a.halfH + 0.02:
          w.pushContact(i, j, cornersB[k].x, cornersB[k].y, bestNx, bestNy, minOverlap)
          foundPoints += 1
          if foundPoints >= 2:
            break

      if foundPoints == 0:
        let cornersA = boxCorners(a)
        for k in 0 .. 3:
          let rx = cornersA[k].x - b.x
          let ry = cornersA[k].y - b.y
          let lx = cb * rx + sb * ry
          let ly = -sb * rx + cb * ry
          if abs(lx) <= b.halfW + 0.02 and abs(ly) <= b.halfH + 0.02:
            w.pushContact(i, j, cornersA[k].x, cornersA[k].y, bestNx, bestNy, minOverlap)
            foundPoints += 1
            if foundPoints >= 2:
              break

      if foundPoints == 0:
        let px = 0.5 * (a.x + b.x)
        let py = 0.5 * (a.y + b.y)
        w.pushContact(i, j, px, py, bestNx, bestNy, minOverlap)

proc stepSplitImpulse*(w: var World, dt: float64, velocityIters: int32, positionIters: int32): float64 =
  # 1. Integrate external forces into true velocities; clear pseudo-velocities
  for i in 0 ..< w.numBodies:
    if w.bodies[i].invMass > 0.0:
      w.bodies[i].vy -= w.gravity * dt
    w.bodies[i].pvx = 0.0
    w.bodies[i].pvy = 0.0
    w.bodies[i].pomega = 0.0

  # 2. Detect contact manifold
  w.generateContacts()

  # 3. Solve velocity constraints (ONLY true velocity, zero Baumgarte bias!)
  for iter in 0 ..< velocityIters:
    for cIdx in 0 ..< w.numContacts:
      var c = w.contacts[cIdx]
      let hasA = c.a >= 0
      let invMa = if hasA: w.bodies[c.a].invMass else: 0.0
      let invIa = if hasA: w.bodies[c.a].invInertia else: 0.0
      let invMb = w.bodies[c.b].invMass
      let invIb = w.bodies[c.b].invInertia

      let rax = if hasA: c.px - w.bodies[c.a].x else: 0.0
      let ray = if hasA: c.py - w.bodies[c.a].y else: 0.0
      let rbx = c.px - w.bodies[c.b].x
      let rby = c.py - w.bodies[c.b].y

      let vax = if hasA: w.bodies[c.a].vx - w.bodies[c.a].omega * ray else: 0.0
      let vay = if hasA: w.bodies[c.a].vy + w.bodies[c.a].omega * rax else: 0.0
      let vbx = w.bodies[c.b].vx - w.bodies[c.b].omega * rby
      let vby = w.bodies[c.b].vy + w.bodies[c.b].omega * rbx

      let rvx = vbx - vax
      let rvy = vby - vay

      # Normal impulse
      let vn = rvx * c.nx + rvy * c.ny
      let rAcrossN = rax * c.ny - ray * c.nx
      let rBcrossN = rbx * c.ny - rby * c.nx
      let kN = invMa + invMb + rAcrossN * rAcrossN * invIa + rBcrossN * rBcrossN * invIb
      if kN <= 1e-12:
        continue

      let rest = if hasA: min(w.bodies[c.a].restitution, w.bodies[c.b].restitution)
                 else: w.bodies[c.b].restitution
      let bounce = if vn < -1.0: -rest * vn else: 0.0
      var dJn = (-vn + bounce) / kN
      let oldJn = c.normalImpulse
      c.normalImpulse = max(oldJn + dJn, 0.0)
      dJn = c.normalImpulse - oldJn

      let pnx = dJn * c.nx
      let pny = dJn * c.ny
      if hasA:
        w.bodies[c.a].vx -= pnx * invMa
        w.bodies[c.a].vy -= pny * invMa
        w.bodies[c.a].omega -= (rax * pny - ray * pnx) * invIa
      w.bodies[c.b].vx += pnx * invMb
      w.bodies[c.b].vy += pny * invMb
      w.bodies[c.b].omega += (rbx * pny - rby * pnx) * invIb

      # Tangent (Coulomb friction)
      let tx = -c.ny
      let ty = c.nx
      let vax2 = if hasA: w.bodies[c.a].vx - w.bodies[c.a].omega * ray else: 0.0
      let vay2 = if hasA: w.bodies[c.a].vy + w.bodies[c.a].omega * rax else: 0.0
      let vbx2 = w.bodies[c.b].vx - w.bodies[c.b].omega * rby
      let vby2 = w.bodies[c.b].vy + w.bodies[c.b].omega * rbx
      let vt = (vbx2 - vax2) * tx + (vby2 - vay2) * ty
      let rAcrossT = rax * ty - ray * tx
      let rBcrossT = rbx * ty - rby * tx
      let kT = invMa + invMb + rAcrossT * rAcrossT * invIa + rBcrossT * rBcrossT * invIb
      if kT > 1e-12:
        let mu = if hasA: sqrt(w.bodies[c.a].friction * w.bodies[c.b].friction)
                 else: w.bodies[c.b].friction
        let maxF = mu * c.normalImpulse
        var dJt = -vt / kT
        let oldJt = c.tangentImpulse
        c.tangentImpulse = clamp(oldJt + dJt, -maxF, maxF)
        dJt = c.tangentImpulse - oldJt

        let ptx = dJt * tx
        let pty = dJt * ty
        if hasA:
          w.bodies[c.a].vx -= ptx * invMa
          w.bodies[c.a].vy -= pty * invMa
          w.bodies[c.a].omega -= (rax * pty - ray * ptx) * invIa
        w.bodies[c.b].vx += ptx * invMb
        w.bodies[c.b].vy += pty * invMb
        w.bodies[c.b].omega += (rbx * pty - rby * ptx) * invIb

      w.contacts[cIdx] = c

  # 4. Solve split-impulse pseudo-velocity positional stabilization
  var totalPseudoImpulse = 0.0
  for iter in 0 ..< positionIters:
    for cIdx in 0 ..< w.numContacts:
      var c = w.contacts[cIdx]
      let penError = max(c.penetration - w.slop, 0.0)
      if penError <= 0.0:
        continue
      let hasA = c.a >= 0
      let invMa = if hasA: w.bodies[c.a].invMass else: 0.0
      let invIa = if hasA: w.bodies[c.a].invInertia else: 0.0
      let invMb = w.bodies[c.b].invMass
      let invIb = w.bodies[c.b].invInertia

      let rax = if hasA: c.px - w.bodies[c.a].x else: 0.0
      let ray = if hasA: c.py - w.bodies[c.a].y else: 0.0
      let rbx = c.px - w.bodies[c.b].x
      let rby = c.py - w.bodies[c.b].y

      let pvax = if hasA: w.bodies[c.a].pvx - w.bodies[c.a].pomega * ray else: 0.0
      let pvay = if hasA: w.bodies[c.a].pvy + w.bodies[c.a].pomega * rax else: 0.0
      let pvbx = w.bodies[c.b].pvx - w.bodies[c.b].pomega * rby
      let pvby = w.bodies[c.b].pvy + w.bodies[c.b].pomega * rbx

      let pvn = (pvbx - pvax) * c.nx + (pvby - pvay) * c.ny
      let rAcrossN = rax * c.ny - ray * c.nx
      let rBcrossN = rbx * c.ny - rby * c.nx
      let kN = invMa + invMb + rAcrossN * rAcrossN * invIa + rBcrossN * rBcrossN * invIb
      if kN <= 1e-12:
        continue

      let targetPv = (w.baumgarte / dt) * penError
      var dJp = (targetPv - pvn) / kN
      let oldJp = c.pseudoImpulse
      c.pseudoImpulse = max(oldJp + dJp, 0.0)
      dJp = c.pseudoImpulse - oldJp
      totalPseudoImpulse += abs(dJp)

      let px = dJp * c.nx
      let py = dJp * c.ny
      if hasA:
        w.bodies[c.a].pvx -= px * invMa
        w.bodies[c.a].pvy -= py * invMa
        w.bodies[c.a].pomega -= (rax * py - ray * px) * invIa
      w.bodies[c.b].pvx += px * invMb
      w.bodies[c.b].pvy += py * invMb
      w.bodies[c.b].pomega += (rbx * py - rby * px) * invIb
      w.contacts[cIdx] = c

  # 5. Integrate positions using (true velocity + split pseudo-velocity)
  for i in 0 ..< w.numBodies:
    if w.bodies[i].invMass > 0.0:
      w.bodies[i].x += (w.bodies[i].vx + w.bodies[i].pvx) * dt
      w.bodies[i].y += (w.bodies[i].vy + w.bodies[i].pvy) * dt
      w.bodies[i].angle += (w.bodies[i].omega + w.bodies[i].pomega) * dt

  result = totalPseudoImpulse
