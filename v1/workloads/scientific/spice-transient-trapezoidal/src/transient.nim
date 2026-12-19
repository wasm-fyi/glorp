# SPICE DC operating point and adaptive transient engine with LTE step control
# and trapezoidal-ringing detection / Gear-2 damping suppression.

import linalg
import math_det
import models
import stamps
import types

proc solveNewton*(
  c: var Circuit,
  isTransient: bool,
  t, h, hPrev: float64,
  meth: IntegMethod,
  gmin: float64,
  sourceScale: float64,
  maxIters: int32,
  itersUsed: var int32
): bool =
  let n = c.nUnknowns
  var prevSol: array[MAX_UNKNOWNS, float64]
  for i in 0 ..< n:
    prevSol[i] = c.sol[i]

  for iter in 1 .. maxIters:
    itersUsed = iter
    stampSystem(c, isTransient, t, h, hPrev, meth, gmin, sourceScale)
    if not solveMNA(c):
      return false

    # Apply SPICE pnjlim to diode & BJT junction voltages
    var limited = false
    for i in 0 ..< c.nDiodes:
      let d = c.diodes[i]
      let vdRaw = nodeVolt(c.sol, d.anode) - nodeVolt(c.sol, d.cathode)
      let vdLim = pnjlim(vdRaw, d.vdPrev, d.nEmit * d.vt, d.vCrit, limited)
      c.diodes[i].vdPrev = vdLim

    for i in 0 ..< c.nBjts:
      let q = c.bjts[i]
      let vbeRaw = nodeVolt(c.sol, q.nb) - nodeVolt(c.sol, q.ne)
      let vbcRaw = nodeVolt(c.sol, q.nb) - nodeVolt(c.sol, q.nc)
      c.bjts[i].vbePrev = pnjlim(vbeRaw, q.vbePrev, q.vt, q.vCrit, limited)
      c.bjts[i].vbcPrev = pnjlim(vbcRaw, q.vbcPrev, q.vt, q.vCrit, limited)

    # Check convergence on all node voltages and branch currents
    var maxDiff = 0.0
    for i in 0 ..< n:
      let diff = detFabs(c.sol[i] - prevSol[i])
      let tol = 1.0e-7 + 1.0e-5 * detMax(detFabs(c.sol[i]), detFabs(prevSol[i]))
      let rel = diff / tol
      if rel > maxDiff:
        maxDiff = rel
      prevSol[i] = c.sol[i]

    if not limited and maxDiff <= 1.0:
      return true

  return false

# Solve DC operating point with source-stepping homotopy fallback
proc solveDCOP*(c: var Circuit): bool =
  for i in 0 ..< c.nUnknowns:
    c.sol[i] = 0.0
  for i in 0 ..< c.nDiodes:
    c.diodes[i].vdPrev = 0.0
  for i in 0 ..< c.nBjts:
    c.bjts[i].vbePrev = 0.5
    c.bjts[i].vbcPrev = 0.0

  var iters: int32 = 0
  if solveNewton(c, false, 0.0, 1.0, 1.0, imBackEuler, GMIN_DEFAULT, 1.0, 60, iters):
    return true

  # Source-stepping homotopy (5 ramps from 0.2 to 1.0)
  for step in 1 .. 5:
    let scale = float64(step) * 0.2
    if not solveNewton(c, false, 0.0, 1.0, 1.0, imBackEuler, 1.0e-9, scale, 60, iters):
      return false
  return solveNewton(c, false, 0.0, 1.0, 1.0, imBackEuler, GMIN_DEFAULT, 1.0, 60, iters)

# Commit accepted time step into reactive element history
proc commitStep*(c: var Circuit, h, hPrev: float64, meth: IntegMethod) =
  for i in 0 ..< c.nCaps:
    let cap = c.caps[i]
    let vNow = nodeVolt(c.sol, cap.n1) - nodeVolt(c.sol, cap.n2)
    var iNow: float64
    case meth
    of imBackEuler:
      iNow = (cap.c / h) * (vNow - cap.vPrev)
    of imTrapezoidal:
      iNow = (2.0 * cap.c / h) * (vNow - cap.vPrev) - cap.iPrev
    of imGear2:
      let (a0, a1, a2) = gear2Coeffs(h, hPrev)
      iNow = (cap.c / h) * (a0 * vNow + a1 * cap.vPrev + a2 * cap.vPrev2)
    c.caps[i].vPrev2 = cap.vPrev
    c.caps[i].vPrev = vNow
    c.caps[i].iPrev2 = cap.iPrev
    c.caps[i].iPrev = iNow

  for i in 0 ..< c.nInds:
    let ind = c.inds[i]
    let iNow = c.sol[ind.branchIdx]
    let vNow = nodeVolt(c.sol, ind.n1) - nodeVolt(c.sol, ind.n2)
    c.inds[i].iPrev2 = ind.iPrev
    c.inds[i].iPrev = iNow
    c.inds[i].vPrev2 = ind.vPrev
    c.inds[i].vPrev = vNow

  for i in 0 ..< c.nDiodes:
    let d = c.diodes[i]
    let vdNow = nodeVolt(c.sol, d.anode) - nodeVolt(c.sol, d.cathode)
    let ev = evalDiode(d, vdNow, GMIN_DEFAULT)
    var icNow: float64
    case meth
    of imBackEuler:
      icNow = (ev.qd - d.qdPrev) / h
    of imTrapezoidal:
      icNow = (2.0 / h) * (ev.qd - d.qdPrev) - d.icPrev
    of imGear2:
      let (a0, a1, a2) = gear2Coeffs(h, hPrev)
      icNow = (a0 * ev.qd + a1 * d.qdPrev + a2 * d.qdPrev2) / h
    c.diodes[i].vdStepPrev2 = d.vdStepPrev
    c.diodes[i].vdStepPrev = vdNow
    c.diodes[i].vdPrev = vdNow
    c.diodes[i].qdPrev2 = d.qdPrev
    c.diodes[i].qdPrev = ev.qd
    c.diodes[i].icPrev = icNow

  for i in 0 ..< c.nBjts:
    let q = c.bjts[i]
    c.bjts[i].vbePrev = nodeVolt(c.sol, q.nb) - nodeVolt(c.sol, q.ne)
    c.bjts[i].vbcPrev = nodeVolt(c.sol, q.nb) - nodeVolt(c.sol, q.nc)

  for i in 0 ..< c.nUnknowns:
    c.solPrev3[i] = c.solPrev2[i]
    c.solPrev2[i] = c.solPrev[i]
    c.solPrev[i] = c.sol[i]

# Compute next PULSE breakpoint after time t
proc nextBreakpoint(c: Circuit, t, tStop: float64): float64 =
  var tNext = tStop
  for i in 0 ..< c.nVsrcs:
    let vs = c.vsrcs[i]
    if vs.kind == wfPulse and vs.period > 0.0:
      if t < vs.delay - 1.0e-15:
        if vs.delay < tNext: tNext = vs.delay
      else:
        let k = int64((t - vs.delay) / vs.period)
        let base = vs.delay + float64(k) * vs.period
        let pts = [
          base + vs.tr,
          base + vs.tr + vs.pw,
          base + vs.tr + vs.pw + vs.tf,
          base + vs.period
        ]
        for p in pts:
          if p > t + 1.0e-14 and p < tNext:
            tNext = p
  return tNext

# Detect classic trapezoidal 2-delta alternating oscillation in capacitor currents
# or inductor voltages (ringing indicator).
proc detectTrapRinging(c: Circuit): bool =
  for i in 0 ..< c.nCaps:
    let cap = c.caps[i]
    let d1 = cap.iPrev - cap.iPrev2
    let mag = detMax(detFabs(cap.iPrev), detFabs(cap.iPrev2))
    if mag > 1.0e-5 and cap.iPrev * cap.iPrev2 < 0.0 and detFabs(d1) > 1.2 * mag:
      return true
  for i in 0 ..< c.nInds:
    let ind = c.inds[i]
    let d1 = ind.vPrev - ind.vPrev2
    let mag = detMax(detFabs(ind.vPrev), detFabs(ind.vPrev2))
    if mag > 0.05 and ind.vPrev * ind.vPrev2 < 0.0 and detFabs(d1) > 1.2 * mag:
      return true
  return false

proc runTransient*(
  c: var Circuit,
  tStop: float64,
  hInit: float64,
  hMin: float64,
  hMax: float64,
  outNode: int32,
  forceGear2: bool
): TransientMetrics =
  var m = TransientMetrics(
    minOut: 1.0e30,
    maxOut: -1.0e30,
    waveHash: FNV_OFFSET
  )

  # 1. Solve DC Operating Point
  discard solveDCOP(c)

  # Initialize reactive histories from DC OP
  for i in 0 ..< c.nCaps:
    let v0 = nodeVolt(c.sol, c.caps[i].n1) - nodeVolt(c.sol, c.caps[i].n2)
    c.caps[i].vPrev = v0
    c.caps[i].vPrev2 = v0
    c.caps[i].iPrev = 0.0
    c.caps[i].iPrev2 = 0.0
  for i in 0 ..< c.nInds:
    let i0 = c.sol[c.inds[i].branchIdx]
    c.inds[i].iPrev = i0
    c.inds[i].iPrev2 = i0
    c.inds[i].vPrev = 0.0
    c.inds[i].vPrev2 = 0.0
  for i in 0 ..< c.nDiodes:
    let vd0 = nodeVolt(c.sol, c.diodes[i].anode) - nodeVolt(c.sol, c.diodes[i].cathode)
    let ev = evalDiode(c.diodes[i], vd0, GMIN_DEFAULT)
    c.diodes[i].vdPrev = vd0
    c.diodes[i].vdStepPrev = vd0
    c.diodes[i].vdStepPrev2 = vd0
    c.diodes[i].qdPrev = ev.qd
    c.diodes[i].qdPrev2 = ev.qd
    c.diodes[i].icPrev = 0.0
  for i in 0 ..< c.nUnknowns:
    c.solPrev[i] = c.sol[i]
    c.solPrev2[i] = c.sol[i]
    c.solPrev3[i] = c.sol[i]

  var t = 0.0
  var h = detMin(hInit, hMax)
  var hPrev = h
  var hPrev2 = h
  var gear2Cooldown: int32 = 0
  var vSqIntegral = 0.0
  var vPrevOut = nodeVolt(c.sol, outNode)
  const MAX_STEPS = 4000

  while t < tStop - 1.0e-14 and m.acceptedSteps < MAX_STEPS:
    let tBp = nextBreakpoint(c, t, tStop)
    var hitBreakpoint = false
    if t + h >= tBp - 1.0e-15:
      h = tBp - t
      hitBreakpoint = true
    if h < hMin and not hitBreakpoint:
      h = hMin

    # Choose integration method:
    # Step 0 -> Backward Euler startup; otherwise Trapezoidal with Gear-2 ringing suppression
    var meth: IntegMethod
    if m.acceptedSteps == 0:
      meth = imBackEuler
    elif forceGear2:
      meth = imGear2
    elif gear2Cooldown > 0:
      meth = imGear2
    else:
      meth = imTrapezoidal

    # Predictor seed from linear extrapolation
    for i in 0 ..< c.nUnknowns:
      if m.acceptedSteps >= 1 and hPrev > 0.0:
        let ratio = detMin(h / hPrev, 2.0)
        c.sol[i] = c.solPrev[i] + ratio * (c.solPrev[i] - c.solPrev2[i])
      else:
        c.sol[i] = c.solPrev[i]
    for i in 0 ..< c.nDiodes:
      c.diodes[i].vdPrev = c.diodes[i].vdStepPrev
    for i in 0 ..< c.nBjts:
      c.bjts[i].vbePrev = nodeVolt(c.solPrev, c.bjts[i].nb) - nodeVolt(c.solPrev, c.bjts[i].ne)
      c.bjts[i].vbcPrev = nodeVolt(c.solPrev, c.bjts[i].nb) - nodeVolt(c.solPrev, c.bjts[i].nc)

    var iters: int32 = 0
    let ok = solveNewton(c, true, t + h, h, hPrev, meth, GMIN_DEFAULT, 1.0, 35, iters)
    m.newtonIters += iters

    if not ok:
      # Reject step and cut timestep by 4x
      inc m.rejectedSteps
      h = detMax(h * 0.25, hMin)
      if h <= hMin * 1.01:
        # Emergency BackEuler step to power through stiff discontinuity
        discard solveNewton(c, true, t + h, h, hPrev, imBackEuler, 1.0e-9, 1.0, 50, iters)
        m.newtonIters += iters
      else:
        continue

    # Estimate Local Truncation Error (LTE) via 3rd divided difference on node voltages
    var lteRatio = 0.25
    if m.acceptedSteps >= 2 and hPrev > 0.0 and hPrev2 > 0.0:
      var maxRatio = 0.0
      for i in 0 ..< c.nNodes:
        let d1 = (c.sol[i] - c.solPrev[i]) / h
        let d2 = (c.solPrev[i] - c.solPrev2[i]) / hPrev
        let d3 = (c.solPrev2[i] - c.solPrev3[i]) / hPrev2
        let dd1 = (d1 - d2) / (0.5 * (h + hPrev))
        let dd2 = (d2 - d3) / (0.5 * (hPrev + hPrev2))
        let dd3 = (dd1 - dd2) / ((h + hPrev + hPrev2) / 3.0)
        # Trapezoidal LTE = (1/12) * h^3 * |x'''|; Gear-2 LTE = (2/9) * h^3 * |x'''|
        let coeff = if meth == imTrapezoidal: (1.0 / 12.0) else: (2.0 / 9.0)
        let lte = coeff * h * h * h * detFabs(dd3)
        let tol = 2.0e-4 + 4.0e-3 * detMax(detFabs(c.sol[i]), detFabs(c.solPrev[i]))
        let r = lte / tol
        if r > maxRatio:
          maxRatio = r
      lteRatio = maxRatio

    # Reject if LTE is excessive (unless already at hMin)
    if lteRatio > 4.0 and h > hMin * 1.5 and not hitBreakpoint:
      inc m.rejectedSteps
      h = detMax(h * 0.5, hMin)
      continue

    # Accept step!
    commitStep(c, h, hPrev, meth)
    t += h
    inc m.acceptedSteps

    if gear2Cooldown > 0:
      dec gear2Cooldown

    # Trigger Gear-2 ringing suppression on breakpoint or detected 2-delta oscillation
    if not forceGear2 and m.acceptedSteps >= 2:
      if hitBreakpoint or (meth == imTrapezoidal and detectTrapRinging(c)):
        gear2Cooldown = 3
        inc m.gear2Switches

    # Accumulate waveform statistics
    let vOut = nodeVolt(c.sol, outNode)
    vSqIntegral += 0.5 * (vPrevOut * vPrevOut + vOut * vOut) * h
    vPrevOut = vOut
    if vOut < m.minOut: m.minOut = vOut
    if vOut > m.maxOut: m.maxOut = vOut
    for i in 0 ..< c.nInds:
      let il = detFabs(c.sol[c.inds[i].branchIdx])
      if il > m.maxIndCurr: m.maxIndCurr = il

    # Hash waveform periodically for fine-grained determinism verification
    if (m.acceptedSteps and 7) == 0 or t >= tStop - 1.0e-14:
      m.waveHash = fnvMixFloat(m.waveHash, t)
      m.waveHash = fnvMixFloat(m.waveHash, vOut)
      if c.nInds > 0:
        m.waveHash = fnvMixFloat(m.waveHash, c.sol[c.inds[0].branchIdx])

    # Dynamic step-size adjustment for next step
    hPrev2 = hPrev
    hPrev = h
    if hitBreakpoint:
      # Start cleanly after sharp pulse corner
      h = detMin(detMax(hMin * 4.0, h * 0.5), hMax)
    elif iters > 14:
      h = detMax(h * 0.65, hMin)
    elif lteRatio < 0.15 and iters <= 6:
      h = detMin(h * 1.45, hMax)
    elif lteRatio > 1.2:
      h = detMax(h * 0.78, hMin)

  if t > 0.0:
    m.rmsOut = detSqrt(vSqIntegral / t)
  m.waveHash = fnvMixU64(m.waveHash, uint64(m.acceptedSteps))
  m.waveHash = fnvMixU64(m.waveHash, uint64(m.rejectedSteps))
  m.waveHash = fnvMixU64(m.waveHash, uint64(m.gear2Switches))
  m.waveHash = fnvMixFloat(m.waveHash, m.rmsOut)
  m.waveHash = fnvMixFloat(m.waveHash, m.minOut)
  m.waveHash = fnvMixFloat(m.waveHash, m.maxOut)
  m.waveHash = fnvMixFloat(m.waveHash, m.maxIndCurr)
  return m
