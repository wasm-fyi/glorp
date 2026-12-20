# MNA matrix stamping for DC operating point and transient reactive companion models
# (Backward Euler, Trapezoidal, and variable-step Gear-2 / BDF-2).

import models
import types

proc nodeVolt*(sol: array[MAX_UNKNOWNS, float64], node: int32): float64 {.inline.} =
  if node <= 0: 0.0 else: sol[node - 1]

proc stampConductance*(c: var Circuit, n1, n2: int32, g: float64) {.inline.} =
  if n1 > 0:
    c.matA[n1 - 1][n1 - 1] += g
  if n2 > 0:
    c.matA[n2 - 1][n2 - 1] += g
  if n1 > 0 and n2 > 0:
    c.matA[n1 - 1][n2 - 1] -= g
    c.matA[n2 - 1][n1 - 1] -= g

# Current flowing from nPos to nNeg
proc stampCurrent*(c: var Circuit, nPos, nNeg: int32, curr: float64) {.inline.} =
  if nPos > 0:
    c.rhs[nPos - 1] -= curr
  if nNeg > 0:
    c.rhs[nNeg - 1] += curr

proc stampVSourceRow*(c: var Circuit, nPos, nNeg, bIdx: int32, val: float64) {.inline.} =
  if nPos > 0:
    c.matA[nPos - 1][bIdx] += 1.0
    c.matA[bIdx][nPos - 1] += 1.0
  if nNeg > 0:
    c.matA[nNeg - 1][bIdx] -= 1.0
    c.matA[bIdx][nNeg - 1] -= 1.0
  c.rhs[bIdx] += val

proc clearLinearSystem*(c: var Circuit) =
  let n = c.nUnknowns
  for i in 0 ..< n:
    c.rhs[i] = 0.0
    for j in 0 ..< n:
      c.matA[i][j] = 0.0

# Variable-step Gear-2 (BDF-2) coefficients for d/dt x_{n+1} ~= (a0*x_{n+1} + a1*x_n + a2*x_{n-1}) / h
proc gear2Coeffs*(h, hPrev: float64): tuple[a0, a1, a2: float64] {.inline.} =
  let rho = h / hPrev
  let inv = 1.0 / (1.0 + rho)
  result.a0 = (1.0 + 2.0 * rho) * inv
  result.a1 = -(1.0 + rho)
  result.a2 = (rho * rho) * inv

proc stampSystem*(
  c: var Circuit,
  isTransient: bool,
  t: float64,
  h: float64,
  hPrev: float64,
  meth: IntegMethod,
  gmin: float64,
  sourceScale: float64
) =
  clearLinearSystem(c)

  # Subtle node-to-ground Gmin for numerical nonsingularity
  for node in 1 .. c.nNodes:
    c.matA[node - 1][node - 1] += gmin

  # 1. Linear resistors
  for i in 0 ..< c.nRes:
    let r = c.res[i]
    stampConductance(c, r.n1, r.n2, 1.0 / r.r)

  # 2. Independent voltage sources
  for i in 0 ..< c.nVsrcs:
    let vs = c.vsrcs[i]
    let vVal = evalVSource(vs, t) * sourceScale
    stampVSourceRow(c, vs.nPos, vs.nNeg, vs.branchIdx, vVal)

  # 3. Capacitors
  if isTransient:
    for i in 0 ..< c.nCaps:
      let cap = c.caps[i]
      var geq, ieq: float64
      case meth
      of imBackEuler:
        geq = cap.c / h
        ieq = -geq * cap.vPrev
      of imTrapezoidal:
        geq = (2.0 * cap.c) / h
        ieq = -(geq * cap.vPrev + cap.iPrev)
      of imGear2:
        let (a0, a1, a2) = gear2Coeffs(h, hPrev)
        geq = (a0 * cap.c) / h
        ieq = (cap.c / h) * (a1 * cap.vPrev + a2 * cap.vPrev2)
      # Companion: i = geq * v + ieq  (so current source ieq flows n1 -> n2)
      stampConductance(c, cap.n1, cap.n2, geq)
      stampCurrent(c, cap.n1, cap.n2, ieq)
  else:
    # DC OP: capacitors are open circuits with tiny Gmin
    for i in 0 ..< c.nCaps:
      stampConductance(c, c.caps[i].n1, c.caps[i].n2, gmin)

  # 4. Inductors (MNA branch current variable i_L)
  for i in 0 ..< c.nInds:
    let ind = c.inds[i]
    let bIdx = ind.branchIdx
    if ind.n1 > 0:
      c.matA[ind.n1 - 1][bIdx] += 1.0
      c.matA[bIdx][ind.n1 - 1] += 1.0
    if ind.n2 > 0:
      c.matA[ind.n2 - 1][bIdx] -= 1.0
      c.matA[bIdx][ind.n2 - 1] -= 1.0

    if isTransient:
      var req, veq: float64
      case meth
      of imBackEuler:
        req = ind.l / h
        veq = -req * ind.iPrev
      of imTrapezoidal:
        req = (2.0 * ind.l) / h
        veq = -(req * ind.iPrev + ind.vPrev)
      of imGear2:
        let (a0, a1, a2) = gear2Coeffs(h, hPrev)
        req = (a0 * ind.l) / h
        veq = (ind.l / h) * (a1 * ind.iPrev + a2 * ind.iPrev2)
      # v1 - v2 - req * i = veq
      c.matA[bIdx][bIdx] -= req
      c.rhs[bIdx] += veq
    else:
      # DC OP: inductor is short circuit with negligible series resistance
      c.matA[bIdx][bIdx] -= 1.0e-9

  # 5. Nonlinear Shockley diodes (with transient nonlinear junction capacitance)
  for i in 0 ..< c.nDiodes:
    let d = c.diodes[i]
    let vd = d.vdPrev
    let ev = evalDiode(d, vd, gmin)
    var gTot = ev.gd
    var iEq = ev.id - ev.gd * vd

    if isTransient and (d.cjo > 0.0 or d.tt > 0.0):
      var gCap, iCapEq: float64
      case meth
      of imBackEuler:
        gCap = ev.cd / h
        let iCap = (ev.qd - d.qdPrev) / h
        iCapEq = iCap - gCap * vd
      of imTrapezoidal:
        gCap = (2.0 * ev.cd) / h
        let iCap = (2.0 / h) * (ev.qd - d.qdPrev) - d.icPrev
        iCapEq = iCap - gCap * vd
      of imGear2:
        let (a0, a1, a2) = gear2Coeffs(h, hPrev)
        gCap = (a0 * ev.cd) / h
        let iCap = (a0 * ev.qd + a1 * d.qdPrev + a2 * d.qdPrev2) / h
        iCapEq = iCap - gCap * vd
      gTot += gCap
      iEq += iCapEq

    stampConductance(c, d.anode, d.cathode, gTot)
    stampCurrent(c, d.anode, d.cathode, iEq)

  # 6. Nonlinear Ebers-Moll NPN BJTs
  for i in 0 ..< c.nBjts:
    let q = c.bjts[i]
    let ev = evalBJT(q, q.vbePrev, q.vbcPrev, gmin)
    let nc = q.nc
    let nb = q.nb
    let ne = q.ne

    # Linearized terminal currents:
    # ib(vbe, vbc) ~= ib0 + gpi*(vbe - vbe0) + gmu*(vbc - vbc0)
    # ic(vbe, vbc) ~= ic0 + gm*(vbe - vbe0) - go*(vbc - vbc0)
    let ibEq = ev.ib - ev.gpi * q.vbePrev - ev.gmu * q.vbcPrev
    let icEq = ev.ic - ev.gm * q.vbePrev + ev.go * q.vbcPrev

    # Stamp gpi between B and E
    stampConductance(c, nb, ne, ev.gpi)
    # Stamp gmu between B and C
    stampConductance(c, nb, nc, ev.gmu)
    # Stamp VCCS gm * (Vb - Ve) flowing C -> E
    if nc > 0 and nb > 0: c.matA[nc - 1][nb - 1] += ev.gm
    if nc > 0 and ne > 0: c.matA[nc - 1][ne - 1] -= ev.gm
    if ne > 0 and nb > 0: c.matA[ne - 1][nb - 1] -= ev.gm
    if ne > 0 and ne > 0: c.matA[ne - 1][ne - 1] += ev.gm
    # Stamp VCCS -go * (Vb - Vc) flowing C -> E
    if nc > 0 and nb > 0: c.matA[nc - 1][nb - 1] -= ev.go
    if nc > 0 and nc > 0: c.matA[nc - 1][nc - 1] += ev.go
    if ne > 0 and nb > 0: c.matA[ne - 1][nb - 1] += ev.go
    if ne > 0 and nc > 0: c.matA[ne - 1][nc - 1] -= ev.go

    # Independent companion currents: ibEq into B (split as B->E for ibEq and C->E for icEq)
    stampCurrent(c, nb, ne, ibEq)
    stampCurrent(c, nc, ne, icEq)
