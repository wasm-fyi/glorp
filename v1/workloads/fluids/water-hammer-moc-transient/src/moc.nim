{.push checks: off.}

import hydraulics

type
  PenstockSystem* = object
    numReaches*: int
    reaches*: array[MaxReaches, PipeReach]
    dt*: float64
    hRes*: float64
    kEntrance*: float64
    enableCavitation*: bool
    tank*: SurgeTank
    valve*: ValveSchedule
    # State arrays indexed by [reach][node]
    hCurr*: array[MaxReaches, array[MaxNodesPerReach, float64]]
    qCurr*: array[MaxReaches, array[MaxNodesPerReach, float64]]
    hPrev*: array[MaxReaches, array[MaxNodesPerReach, float64]]
    qPrev*: array[MaxReaches, array[MaxNodesPerReach, float64]]
    hNext*: array[MaxReaches, array[MaxNodesPerReach, float64]]
    qNext*: array[MaxReaches, array[MaxNodesPerReach, float64]]
    cavVol*: array[MaxReaches, array[MaxNodesPerReach, float64]]

  TransientMetrics* = object
    maxHead*: float64
    minHead*: float64
    maxSpikeOverStatic*: float64
    totalCavEvents*: uint32
    maxCavVolume*: float64
    finalFlow*: float64

proc nodeElevation*(r: PipeReach; i: int): float64 {.inline.} =
  let frac = float64(i) / float64(r.nSeg)
  r.elevation0 + frac * (r.elevation1 - r.elevation0)

proc resetSystem*(sys: var PenstockSystem) =
  for k in 0 ..< MaxReaches:
    for i in 0 ..< MaxNodesPerReach:
      sys.hCurr[k][i] = 0.0
      sys.qCurr[k][i] = 0.0
      sys.hPrev[k][i] = 0.0
      sys.qPrev[k][i] = 0.0
      sys.hNext[k][i] = 0.0
      sys.qNext[k][i] = 0.0
      sys.cavVol[k][i] = 0.0

proc initSteadyState*(sys: var PenstockSystem; q0: float64; frictionless: bool) =
  resetSystem(sys)
  # Common time step from Courant condition Cr = 1.0 on reach 0
  sys.dt = sys.reaches[0].dx / sys.reaches[0].waveSpeed

  let area0 = sys.reaches[0].area
  var h = sys.hRes
  if not frictionless:
    h -= sys.kEntrance * (q0 * absF64(q0)) / (2.0 * Gravity * area0 * area0)

  for k in 0 ..< sys.numReaches:
    let r = sys.reaches[k]
    let f = if frictionless: 0.0 else: darcyFriction(r, q0)
    let rCoef = (f * r.dx) / (2.0 * Gravity * r.diameter * r.area * r.area)
    for i in 0 .. r.nSeg:
      sys.hCurr[k][i] = h
      sys.hPrev[k][i] = h
      sys.qCurr[k][i] = q0
      sys.qPrev[k][i] = q0
      if i < r.nSeg:
        h -= rCoef * q0 * absF64(q0)

    if sys.tank.enabled and sys.tank.reachAfter == k:
      sys.tank.level = h
      sys.tank.qTank = 0.0

  sys.valve.q0 = q0
  sys.valve.h0Loss = h - sys.valve.hDown

proc brunoneTerm(sys: PenstockSystem; k, i: int; isPlus: bool): float64 {.inline.} =
  let r = sys.reaches[k]
  if r.unsteadyK <= 0.0:
    return 0.0
  let qA = sys.qCurr[k][i]
  let qOld = sys.qPrev[k][i]
  let dQdt = (qA - qOld) / sys.dt
  var dQdx = 0.0
  if isPlus:
    let qRight = if i < r.nSeg: sys.qCurr[k][i + 1] else: qA
    dQdx = (qRight - qA) / r.dx
  else:
    let qLeft = if i > 0: sys.qCurr[k][i - 1] else: qA
    dQdx = (qA - qLeft) / r.dx
  let term = dQdt + r.waveSpeed * signF64(qA) * absF64(dQdx)
  (r.unsteadyK * r.dx) / (2.0 * Gravity * r.area) * term

proc computeCp(sys: PenstockSystem; k, iLeft: int; frictionless: bool): float64 {.inline.} =
  let r = sys.reaches[k]
  let hA = sys.hCurr[k][iLeft]
  let qA = sys.qCurr[k][iLeft]
  let f = if frictionless: 0.0 else: darcyFriction(r, qA)
  let rCoef = (f * r.dx) / (2.0 * Gravity * r.diameter * r.area * r.area)
  let uTerm = if frictionless: 0.0 else: brunoneTerm(sys, k, iLeft, true)
  hA + r.bCoef * qA - rCoef * qA * absF64(qA) - uTerm

proc computeCm(sys: PenstockSystem; k, iRight: int; frictionless: bool): float64 {.inline.} =
  let r = sys.reaches[k]
  let hB = sys.hCurr[k][iRight]
  let qB = sys.qCurr[k][iRight]
  let f = if frictionless: 0.0 else: darcyFriction(r, qB)
  let rCoef = (f * r.dx) / (2.0 * Gravity * r.diameter * r.area * r.area)
  let uTerm = if frictionless: 0.0 else: brunoneTerm(sys, k, iRight, false)
  hB - r.bCoef * qB + rCoef * qB * absF64(qB) + uTerm

proc applyCavitation(sys: var PenstockSystem; k, i: int; hTrial, qInMin, qOutMin: float64;
                     cavEvents: var uint32; maxCavVol: var float64) {.inline.} =
  if not sys.enableCavitation:
    return
  let z = nodeElevation(sys.reaches[k], i)
  let hMin = z + VaporHeadAbs
  if sys.cavVol[k][i] > 0.0 or hTrial < hMin:
    let newVol = sys.cavVol[k][i] + 0.5 * (qOutMin - qInMin) * sys.dt
    if newVol > 0.0:
      sys.hNext[k][i] = hMin
      sys.qNext[k][i] = 0.5 * (qInMin + qOutMin)
      sys.cavVol[k][i] = newVol
      inc cavEvents
      if newVol > maxCavVol:
        maxCavVol = newVol
    else:
      sys.cavVol[k][i] = 0.0

proc stepMoc*(sys: var PenstockSystem; tNext: float64; frictionless: bool;
              cavEvents: var uint32; maxCavVol: var float64) =
  # 1. Upstream reservoir boundary at reach 0, node 0
  block:
    let r0 = sys.reaches[0]
    let cm0 = computeCm(sys, 0, 1, frictionless)
    if frictionless or sys.kEntrance <= 0.0:
      sys.hNext[0][0] = sys.hRes
      sys.qNext[0][0] = (sys.hRes - cm0) / r0.bCoef
    else:
      # H_res - k_ent/(2gA^2) * Q*|Q| = cm0 + B*Q
      let kLoss = sys.kEntrance / (2.0 * Gravity * r0.area * r0.area)
      let b = r0.bCoef
      let dH = sys.hRes - cm0
      var qP = 0.0
      if dH >= 0.0:
        qP = (-b + cSqrt(b * b + 4.0 * kLoss * dH)) / (2.0 * kLoss)
      else:
        qP = (b - cSqrt(b * b - 4.0 * kLoss * dH)) / (2.0 * kLoss)
      sys.qNext[0][0] = qP
      sys.hNext[0][0] = cm0 + b * qP

  # 2. Interior nodes for every reach
  for k in 0 ..< sys.numReaches:
    let r = sys.reaches[k]
    for i in 1 ..< r.nSeg:
      let cp = computeCp(sys, k, i - 1, frictionless)
      let cm = computeCm(sys, k, i + 1, frictionless)
      let hP = 0.5 * (cp + cm)
      let qP = (cp - cm) / (2.0 * r.bCoef)
      sys.hNext[k][i] = hP
      sys.qNext[k][i] = qP
      let z = nodeElevation(r, i)
      let hMin = z + VaporHeadAbs
      let qInMin = (cp - hMin) / r.bCoef
      let qOutMin = (hMin - cm) / r.bCoef
      applyCavitation(sys, k, i, hP, qInMin, qOutMin, cavEvents, maxCavVol)

  # 3. Series junctions (with optional Surge Tank) between reach k and k+1
  for k in 0 ..< (sys.numReaches - 1):
    let rL = sys.reaches[k]
    let rR = sys.reaches[k + 1]
    let nL = rL.nSeg
    let cp = computeCp(sys, k, nL - 1, frictionless)
    let cm = computeCm(sys, k + 1, 1, frictionless)
    let invBL = 1.0 / rL.bCoef
    let invBR = 1.0 / rR.bCoef

    if sys.tank.enabled and sys.tank.reachAfter == k:
      # Implicit orifice + tank elevation step:
      # Q1 = (Cp - Hp)/BL, Q2 = (Hp - Cm)/BR, Q_tank = Q1 - Q2 = Hp*(0 - 1/BL - 1/BR) + Cp/BL + Cm/BR
      # Orifice: Hp - Z_new = kOrif * Q_tank * |Q_tank|, Z_new = Z_old + dt/(2*Atank)*(Q_tank_old + Q_tank)
      let alpha = invBL + invBR
      let beta = cp * invBL + cm * invBR
      let kOrif = 1.0 / (2.0 * Gravity * sys.tank.orificeCdA * sys.tank.orificeCdA)
      let zBase = sys.tank.level + 0.5 * (sys.dt / sys.tank.area) * sys.tank.qTank
      let cDt = 0.5 * (sys.dt / sys.tank.area)
      # Fixed-point / Newton solve for Hp
      var hJ = (beta) / alpha
      for _ in 0 ..< 10:
        let qT = beta - alpha * hJ
        let rhs = zBase + cDt * qT + kOrif * qT * absF64(qT)
        let f = hJ - rhs
        let df = 1.0 + alpha * (cDt + 2.0 * kOrif * absF64(qT))
        let step = f / df
        hJ -= step
        if absF64(step) < 1e-11:
          break
      let qT = beta - alpha * hJ
      sys.tank.level = zBase + cDt * qT
      sys.tank.qTank = qT
      sys.hNext[k][nL] = hJ
      sys.hNext[k + 1][0] = hJ
      sys.qNext[k][nL] = (cp - hJ) * invBL
      sys.qNext[k + 1][0] = (hJ - cm) * invBR
    else:
      let hJ = (cp * invBL + cm * invBR) / (invBL + invBR)
      let qJ = (cp - hJ) * invBL
      sys.hNext[k][nL] = hJ
      sys.hNext[k + 1][0] = hJ
      sys.qNext[k][nL] = qJ
      sys.qNext[k + 1][0] = qJ

  # 4. Downstream control valve at last reach, last node
  block:
    let kLast = sys.numReaches - 1
    let rLast = sys.reaches[kLast]
    let nLast = rLast.nSeg
    let cp = computeCp(sys, kLast, nLast - 1, frictionless)
    let tau = valveTau(sys.valve, tNext)
    if tau <= 1e-12:
      sys.qNext[kLast][nLast] = 0.0
      sys.hNext[kLast][nLast] = cp
    else:
      let q0 = sys.valve.q0
      let h0 = sys.valve.h0Loss
      let cv = (tau * q0) * (tau * q0) / (2.0 * h0)
      let b = rLast.bCoef
      let dH = cp - sys.valve.hDown
      var qP = 0.0
      if dH >= 0.0:
        qP = -b * cv + cSqrt(b * b * cv * cv + 2.0 * cv * dH)
      else:
        qP = b * cv - cSqrt(b * b * cv * cv - 2.0 * cv * dH)
      sys.qNext[kLast][nLast] = qP
      sys.hNext[kLast][nLast] = cp - b * qP
    let hMinLast = nodeElevation(rLast, nLast) + VaporHeadAbs
    let qInMinLast = (cp - hMinLast) / rLast.bCoef
    applyCavitation(sys, kLast, nLast, sys.hNext[kLast][nLast], qInMinLast, sys.qNext[kLast][nLast], cavEvents, maxCavVol)

  # 5. Rotate buffers
  for k in 0 ..< sys.numReaches:
    let n = sys.reaches[k].nSeg
    for i in 0 .. n:
      sys.hPrev[k][i] = sys.hCurr[k][i]
      sys.qPrev[k][i] = sys.qCurr[k][i]
      sys.hCurr[k][i] = sys.hNext[k][i]
      sys.qCurr[k][i] = sys.qNext[k][i]
