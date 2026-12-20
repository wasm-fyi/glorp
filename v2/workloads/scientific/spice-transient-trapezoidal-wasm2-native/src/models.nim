# Nonlinear semiconductor device models: Shockley diode with junction capacitance,
# Ebers-Moll NPN BJT, and Nagel's classic SPICE pnjlim Newton step limiter.

import math_det
import types

const
  GMIN_DEFAULT* = 1.0e-12
  SQRT2* = 1.4142135623730951'f64

proc addDiode*(
  c: var Circuit,
  anode, cathode: int32,
  isat = 1.0e-14,
  nEmit = 1.05,
  vt = 0.02585,
  cjo = 8.0e-12,
  vj = 0.75,
  tt = 2.0e-9
) =
  let idx = c.nDiodes
  let nvt = nEmit * vt
  let vCrit = nvt * detLn(nvt / (SQRT2 * isat))
  c.diodes[idx] = Diode(
    anode: anode, cathode: cathode,
    isat: isat, nEmit: nEmit, vt: vt,
    cjo: cjo, vj: vj, tt: tt, vCrit: vCrit
  )
  c.nDiodes = idx + 1

proc addBJT*(
  c: var Circuit,
  nc, nb, ne: int32,
  isat = 1.0e-15,
  bf = 120.0,
  br = 2.5,
  vaf = 80.0,
  vt = 0.02585
) =
  let idx = c.nBjts
  let vCrit = vt * detLn(vt / (SQRT2 * isat))
  c.bjts[idx] = BJT(
    nc: nc, nb: nb, ne: ne,
    isat: isat, bf: bf, br: br, vaf: vaf, vt: vt, vCrit: vCrit
  )
  c.nBjts = idx + 1

# Nagel's SPICE2/SPICE3 PN-junction voltage limiter (prevents exp overflow during NR).
proc pnjlim*(vNew, vOld, vt, vCrit: float64, limited: var bool): float64 =
  if vNew > vCrit and detFabs(vNew - vOld) > 2.0 * vt:
    limited = true
    if vOld > 0.0:
      let arg = 1.0 + (vNew - vOld) / vt
      if arg > 0.0:
        return vOld + vt * detLn(arg)
      else:
        return vCrit
    else:
      return vt * detLn(vNew / vt)
  elif vNew < -3.0 * vCrit:
    if vOld < 0.0 and vNew < vOld - 2.0:
      limited = true
      return vOld - 2.0
  return vNew

type
  DiodeEval* = object
    id*: float64   # DC Shockley current
    gd*: float64   # d(id)/d(vd)
    qd*: float64   # total junction + diffusion charge
    cd*: float64   # d(qd)/d(vd)

proc evalDiode*(d: Diode, vd: float64, gmin: float64): DiodeEval =
  let nvt = d.nEmit * d.vt
  var id, gd: float64
  if vd >= -5.0 * nvt:
    let ev = detExp(detMin(vd / nvt, 42.0))
    id = d.isat * (ev - 1.0) + gmin * vd
    gd = (d.isat / nvt) * ev + gmin
  else:
    let arg = 3.0 * nvt / (vd * 2.718281828459045)
    let arg3 = arg * arg * arg
    id = -d.isat * (1.0 + arg3) + gmin * vd
    gd = d.isat * 3.0 * arg3 / (-vd) + gmin

  # Nonlinear depletion capacitance (m = 0.5, fc = 0.5) + diffusion charge tt * id
  let fc = 0.5
  let fcp = fc * d.vj
  var qDep, cDep: float64
  if vd < fcp:
    let s = detSqrt(1.0 - vd / d.vj)
    cDep = d.cjo / s
    qDep = 2.0 * d.vj * d.cjo * (1.0 - s)
  else:
    let sFc = detSqrt(1.0 - fc)
    let cFc = d.cjo / sFc
    let slope = cFc / (2.0 * d.vj * (1.0 - fc))
    let dv = vd - fcp
    cDep = cFc + slope * dv
    qDep = 2.0 * d.vj * d.cjo * (1.0 - sFc) + cFc * dv + 0.5 * slope * dv * dv

  let qDiff = d.tt * id
  let cDiff = d.tt * gd
  result = DiodeEval(id: id, gd: gd, qd: qDep + qDiff, cd: cDep + cDiff)

type
  BJTEval* = object
    ic*, ib*: float64
    gpi*, gmu*, gm*, go*: float64

proc evalBJT*(q: BJT, vbe, vbc: float64, gmin: float64): BJTEval =
  let vt = q.vt
  let evbe = detExp(detMin(vbe / vt, 40.0))
  let evbc = detExp(detMin(vbc / vt, 40.0))

  let iFwd = q.isat * (evbe - 1.0)
  let gFwd = (q.isat / vt) * evbe
  let iRev = q.isat * (evbc - 1.0)
  let gRev = (q.isat / vt) * evbc

  # Early effect factor (1 + vce / VAF)
  let vce = vbe - vbc
  let early = detMax(0.2, 1.0 + vce / q.vaf)
  let dEarlyDvbe = 1.0 / q.vaf
  let dEarlyDvbc = -1.0 / q.vaf

  let invBf = 1.0 / q.bf
  let invBr = 1.0 / q.br

  let iTrans = (iFwd - iRev) * early
  let ic = iTrans - invBr * iRev + gmin * vce
  let ib = invBf * iFwd + invBr * iRev + gmin * (vbe + vbc)

  # Exact partial derivatives:
  let gpi = invBf * gFwd + gmin
  let gmu = invBr * gRev + gmin
  let dicDvbe = gFwd * early + (iFwd - iRev) * dEarlyDvbe + gmin
  let dicDvbc = -gRev * early + (iFwd - iRev) * dEarlyDvbc - invBr * gRev - gmin
  result = BJTEval(
    ic: ic, ib: ib,
    gpi: gpi, gmu: gmu,
    gm: dicDvbe, go: -dicDvbc
  )

proc evalVSource*(vs: VSource, t: float64): float64 =
  case vs.kind
  of wfDC:
    return vs.v1
  of wfSin:
    return vs.v1 + vs.v2 * detSin(TWO_PI * vs.freq * t + vs.phase)
  of wfPulse:
    if t <= vs.delay:
      return vs.v1
    let dt = t - vs.delay
    let nPer = float64(int64(dt / vs.period))
    let tau = dt - nPer * vs.period
    if tau < vs.tr:
      return vs.v1 + (vs.v2 - vs.v1) * (tau / vs.tr)
    elif tau < vs.tr + vs.pw:
      return vs.v2
    elif tau < vs.tr + vs.pw + vs.tf:
      return vs.v2 + (vs.v1 - vs.v2) * ((tau - vs.tr - vs.pw) / vs.tf)
    else:
      return vs.v1
