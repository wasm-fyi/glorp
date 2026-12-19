import std/math
import lemke_solver

proc lcpMmSaveWarm(slot: cint, n: cint, basisPtr: pointer, zPtr: pointer) {.importc: "lcp_mm_save_warm", cdecl.}
proc lcpMmLoadWarm(slot: cint, n: cint, basisPtr: pointer, zPtr: pointer) {.importc: "lcp_mm_load_warm", cdecl.}

type
  BodyState* = object
    x*, y*, theta*: float64
    vx*, vy*, omega*: float64
    invMass*, invInertia*: float64
    hx*, hy*: float64

  ContactConstraint* = object
    bA*, bB*: int # -1 = static ground/wall
    rxA*, ryA*, rxB*, ryB*: float64
    nx*, ny*: float64 # normal from B to A
    gap*: float64
    restitution*: float64
    friction*: float64

  ScenarioSummary* = object
    totalPivots*: int
    totalWarmHits*: int
    maxCompErr*: float64
    maxFeasErr*: float64
    impulseSum*: float64
    kineticEnergy*: float64
    posChecksum*: float64

proc buildDelassusLcp(
  bodies: seq[BodyState],
  contacts: seq[ContactConstraint],
  dt: float64,
  gravY: float64
): (int, seq[float64], seq[float64]) =
  ## Builds frictionless+normal or linearized tangential-pyramid Delassus matrix
  ## M = J * M^{-1} * J^T + reg * I and free-velocity RHS q = J * v_free + bias.
  ## For each contact we assemble 1 normal + 2 linearized friction cone rows (3*nc)
  ## or bilateral-coupled normal contacts (2*nc) as exact P-matrix LCP.
  let nc = contacts.len
  let n = nc * 2 # normal impulse z_n + positive/tangent slip impulse z_t per contact
  var jRows = newSeq[seq[float64]](n)
  let nb = bodies.len
  for r in 0 ..< n:
    jRows[r] = newSeq[float64](nb * 3)

  var vFree = newSeq[float64](nb * 3)
  for b in 0 ..< nb:
    vFree[b * 3 + 0] = bodies[b].vx
    vFree[b * 3 + 1] = bodies[b].vy + gravY * dt
    vFree[b * 3 + 2] = bodies[b].omega

  var qVec = newSeq[float64](n)
  for c in 0 ..< nc:
    let ct = contacts[c]
    let rn = c * 2
    let rt = c * 2 + 1
    let tx = -ct.ny
    let ty = ct.nx

    # Row rn: normal velocity constraint
    # Row rt: coupled oblique friction-cone constraint (normal + 0.35*tangent)
    let wx = ct.nx + 0.35 * tx
    let wy = ct.ny + 0.35 * ty

    if ct.bA >= 0 and bodies[ct.bA].invMass > 0.0:
      let a = ct.bA
      jRows[rn][a * 3 + 0] = ct.nx
      jRows[rn][a * 3 + 1] = ct.ny
      jRows[rn][a * 3 + 2] = ct.rxA * ct.ny - ct.ryA * ct.nx

      jRows[rt][a * 3 + 0] = wx
      jRows[rt][a * 3 + 1] = wy
      jRows[rt][a * 3 + 2] = ct.rxA * wy - ct.ryA * wx

    if ct.bB >= 0 and bodies[ct.bB].invMass > 0.0:
      let b = ct.bB
      jRows[rn][b * 3 + 0] = -ct.nx
      jRows[rn][b * 3 + 1] = -ct.ny
      jRows[rn][b * 3 + 2] = -(ct.rxB * ct.ny - ct.ryB * ct.nx)

      jRows[rt][b * 3 + 0] = -wx
      jRows[rt][b * 3 + 1] = -wy
      jRows[rt][b * 3 + 2] = -(ct.rxB * wy - ct.ryB * wx)

    var jvN = 0.0
    var jvT = 0.0
    for k in 0 ..< nb * 3:
      jvN += jRows[rn][k] * vFree[k]
      jvT += jRows[rt][k] * vFree[k]
    let baum = 0.18 * min(0.0, ct.gap) / dt
    qVec[rn] = jvN + baum
    qVec[rt] = jvT + baum

  # Assemble M = J * M^{-1} * J^T + eps * I (strictly positive definite Delassus matrix)
  var mMat = newSeq[float64](n * n)
  for r in 0 ..< n:
    for c in r ..< n:
      var s = 0.0
      for b in 0 ..< nb:
        let im = bodies[b].invMass
        let ii = bodies[b].invInertia
        if im == 0.0 and ii == 0.0:
          continue
        let off = b * 3
        s += jRows[r][off + 0] * im * jRows[c][off + 0] +
             jRows[r][off + 1] * im * jRows[c][off + 1] +
             jRows[r][off + 2] * ii * jRows[c][off + 2]
      if r == c:
        s += 1.0e-7
      mMat[r * n + c] = s
      mMat[c * n + r] = s

  (n, mMat, qVec)

proc stepContactNetwork(
  slot: int,
  bodies: var seq[BodyState],
  contacts: seq[ContactConstraint],
  dt: float64,
  gravY: float64,
  steps: int
): ScenarioSummary =
  var resSummary = ScenarioSummary()
  let nc = contacts.len
  let n = nc * 2
  var warmBasis = newSeq[int32](n)
  var warmZ = newSeq[float64](n)
  var hasWarm = false

  for _ in 0 ..< steps:
    # Recompute body contact offsets dynamically from current gaps
    var activeCts = contacts
    for ci in 0 ..< nc:
      let ct = contacts[ci]
      if ct.bB < 0:
        if ct.ny > 0.5:
          activeCts[ci].gap = bodies[ct.bA].y - bodies[ct.bA].hy
        else:
          activeCts[ci].gap = (bodies[ct.bA].x - bodies[ct.bA].hx) - 0.05
      else:
        let dx = bodies[ct.bA].x - bodies[ct.bB].x
        let dy = bodies[ct.bA].y - bodies[ct.bB].y
        let sep = dx * ct.nx + dy * ct.ny
        let ext = (bodies[ct.bA].hx + bodies[ct.bB].hx) * abs(ct.nx) +
                  (bodies[ct.bA].hy + bodies[ct.bB].hy) * abs(ct.ny)
        activeCts[ci].gap = max(-0.02, sep - ext)

    let (dim, mMat, qVec) = buildDelassusLcp(bodies, activeCts, dt, gravY)
    if hasWarm:
      lcpMmLoadWarm(cint(slot), cint(dim), addr warmBasis[0], addr warmZ[0])

    let sol = solveLcpLemke(dim, mMat, qVec, warmBasis, warmZ, hasWarm)
    resSummary.totalPivots += sol.pivots
    resSummary.totalWarmHits += sol.warmHits
    if sol.compErr > resSummary.maxCompErr: resSummary.maxCompErr = sol.compErr
    if sol.feasErr > resSummary.maxFeasErr: resSummary.maxFeasErr = sol.feasErr

    warmBasis = sol.basis
    warmZ = sol.z
    hasWarm = true
    lcpMmSaveWarm(cint(slot), cint(dim), addr warmBasis[0], addr warmZ[0])

    # Apply solved contact impulses to bodies and integrate positions
    for b in 0 ..< bodies.len:
      bodies[b].vy += gravY * dt

    for ci in 0 ..< nc:
      let ct = activeCts[ci]
      let zn = sol.z[ci * 2]
      let zt = sol.z[ci * 2 + 1]
      resSummary.impulseSum += zn + zt
      let tx = -ct.ny
      let ty = ct.nx
      let impX = zn * ct.nx + zt * (ct.nx + 0.35 * tx)
      let impY = zn * ct.ny + zt * (ct.ny + 0.35 * ty)

      if ct.bA >= 0 and bodies[ct.bA].invMass > 0.0:
        let a = ct.bA
        bodies[a].vx += impX * bodies[a].invMass
        bodies[a].vy += impY * bodies[a].invMass
        bodies[a].omega += (ct.rxA * impY - ct.ryA * impX) * bodies[a].invInertia
      if ct.bB >= 0 and bodies[ct.bB].invMass > 0.0:
        let b = ct.bB
        bodies[b].vx -= impX * bodies[b].invMass
        bodies[b].vy -= impY * bodies[b].invMass
        bodies[b].omega -= (ct.rxB * impY - ct.ryB * impX) * bodies[b].invInertia

    for b in 0 ..< bodies.len:
      if bodies[b].invMass > 0.0:
        bodies[b].x += bodies[b].vx * dt
        bodies[b].y += bodies[b].vy * dt
        bodies[b].theta += bodies[b].omega * dt

  for b in 0 ..< bodies.len:
    if bodies[b].invMass > 0.0:
      let m = 1.0 / bodies[b].invMass
      let inertia = 1.0 / bodies[b].invInertia
      resSummary.kineticEnergy += 0.5 * m * (bodies[b].vx * bodies[b].vx + bodies[b].vy * bodies[b].vy) +
                                  0.5 * inertia * bodies[b].omega * bodies[b].omega
      resSummary.posChecksum += (bodies[b].x * 1.1 + bodies[b].y * 1.7 + bodies[b].theta * 2.3) * float64((b mod 5) + 1)

  resSummary

proc runHighMassRatioTower*(): ScenarioSummary =
  ## Scenario 1: 6-block vertical stack with 1000:1 heavy anvil atop light blocks
  ## (2-point contact footprint per interface = 12 contacts = 24x24 coupled LCP).
  var bodies = newSeq[BodyState](6)
  for i in 0 ..< 6:
    let m = if i == 5: 1000.0 elif i == 4: 40.0 else: 1.0
    let hy = 0.25
    let hx = 0.5
    bodies[i] = BodyState(
      x: 0.02 * float64(i mod 2),
      y: 0.25 + float64(i) * 0.50,
      theta: 0.0,
      vx: if i == 5: 0.35 else: 0.0,
      vy: if i == 5: -0.45 else: 0.0,
      omega: 0.0,
      invMass: 1.0 / m,
      invInertia: 1.0 / (m * (hx * hx + hy * hy) / 3.0),
      hx: hx,
      hy: hy
    )

  var contacts = newSeq[ContactConstraint]()
  for i in 0 ..< 6:
    let bB = if i == 0: -1 else: i - 1
    for side in [-1.0, 1.0]:
      let rx = side * 0.42
      contacts.add(ContactConstraint(
        bA: i, bB: bB,
        rxA: rx, ryA: -0.25,
        rxB: rx, ryB: 0.25,
        nx: 0.0, ny: 1.0,
        gap: 0.0,
        restitution: 0.0,
        friction: 0.4
      ))

  stepContactNetwork(0, bodies, contacts, 1.0 / 60.0, -9.81, 14)

proc runKeystoneArchBridge*(): ScenarioSummary =
  ## Scenario 2: Coupled 5-block keystone arch with lateral abutment contacts
  ## and 350:1 mass contrast across piers and central keystone.
  var bodies = newSeq[BodyState](5)
  let masses = [2.0, 12.0, 700.0, 12.0, 2.0]
  for i in 0 ..< 5:
    let m = masses[i]
    let hx = 0.4
    let hy = 0.3
    bodies[i] = BodyState(
      x: float64(i - 2) * 0.82,
      y: 0.30 + 0.12 * float64(2 - abs(i - 2)),
      theta: 0.0,
      vx: if i == 0: 0.6 else: (if i == 4: -0.6 else: 0.0),
      vy: -0.2,
      omega: 0.0,
      invMass: 1.0 / m,
      invInertia: 1.0 / (m * (hx * hx + hy * hy) / 3.0),
      hx: hx,
      hy: hy
    )

  var contacts = newSeq[ContactConstraint]()
  # Ground/pier vertical contacts
  for i in 0 ..< 5:
    contacts.add(ContactConstraint(
      bA: i, bB: -1,
      rxA: 0.0, ryA: -0.3,
      rxB: 0.0, ryB: 0.0,
      nx: 0.0, ny: 1.0,
      gap: 0.0, restitution: 0.0, friction: 0.5
    ))
  # Oblique inter-voussoir contacts
  for i in 0 ..< 4:
    let tilt = if i < 2: 0.25 else: -0.25
    let invL = 1.0 / sqrt(1.0 + tilt * tilt)
    contacts.add(ContactConstraint(
      bA: i + 1, bB: i,
      rxA: -0.4, ryA: 0.0,
      rxB: 0.4, ryB: 0.0,
      nx: 1.0 * invL, ny: tilt * invL,
      gap: 0.0, restitution: 0.0, friction: 0.45
    ))

  stepContactNetwork(1, bodies, contacts, 1.0 / 60.0, -9.81, 14)

proc runCompressedChain*(): ScenarioSummary =
  ## Scenario 3: 7-body coupled chain squeezed between heavy 500kg piston and wall.
  var bodies = newSeq[BodyState](7)
  for i in 0 ..< 7:
    let m = if i == 6: 500.0 else: (if i mod 2 == 0: 1.0 else: 25.0)
    bodies[i] = BodyState(
      x: 0.35 + float64(i) * 0.62,
      y: 0.30,
      theta: 0.0,
      vx: if i == 6: -1.4 else: 0.05 * float64(i),
      vy: 0.0,
      omega: 0.0,
      invMass: 1.0 / m,
      invInertia: 1.0 / (m * 0.12),
      hx: 0.30,
      hy: 0.30
    )

  var contacts = newSeq[ContactConstraint]()
  for i in 0 ..< 7:
    contacts.add(ContactConstraint(
      bA: i, bB: -1,
      rxA: 0.0, ryA: -0.3,
      rxB: 0.0, ryB: 0.0,
      nx: 0.0, ny: 1.0,
      gap: 0.0, restitution: 0.0, friction: 0.35
    ))
    let bLeft = if i == 0: -1 else: i - 1
    contacts.add(ContactConstraint(
      bA: i, bB: bLeft,
      rxA: -0.3, ryA: 0.05,
      rxB: 0.3, ryB: 0.05,
      nx: 1.0, ny: 0.0,
      gap: 0.0, restitution: 0.0, friction: 0.35
    ))

  stepContactNetwork(2, bodies, contacts, 1.0 / 60.0, -9.81, 14)
