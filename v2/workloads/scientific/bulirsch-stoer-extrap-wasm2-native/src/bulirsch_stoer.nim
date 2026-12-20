{.push checks: off.}

import math_det

const
  KMAXX* = 8
  IMAXX* = KMAXX + 1
  SAFE1 = 0.25
  SAFE2 = 0.7
  REDMAX = 1e-5
  REDMIN = 0.7
  TINY = 1e-30
  SCALMX = 0.1

type
  OdeRhs* = proc(t: float64, y: openArray[float64], dydt: var openArray[float64]) {.nimcall.}

  BsStats* = object
    acceptedSteps*: int
    rejectedSteps*: int
    rhsEvals*: int
    maxOrderUsed*: int
    lastH*: float64

  BsTableau = object
    d: seq[float64] # (KMAXX) * n flattened rational extrapolation tableau
    x: seq[float64] # x_k = (H / n_k)^2 for k = 0 ..< IMAXX
    nseq: array[IMAXX, int]
    a: array[IMAXX, float64]
    alf: array[KMAXX, array[KMAXX, float64]]
    epsold: float64
    kmax: int
    kopt: int
    first: bool

proc initTableau(tab: var BsTableau, n: int, eps: float64) =
  tab.nseq = [2, 4, 6, 8, 10, 12, 14, 16, 18]
  tab.d = newSeq[float64](n * KMAXX)
  tab.x = newSeq[float64](IMAXX)
  tab.epsold = -1.0
  tab.first = true
  let eps1 = SAFE1 * eps
  tab.a[0] = float64(tab.nseq[0] + 1)
  for k in 0 ..< KMAXX:
    tab.a[k + 1] = tab.a[k] + float64(tab.nseq[k + 1])
  for iq in 1 ..< KMAXX:
    for k in 0 ..< iq:
      let expRatio = (tab.a[k + 1] - tab.a[iq + 1]) / ((tab.a[iq + 1] - tab.a[0] + 1.0) * float64(2 * k + 3))
      tab.alf[k][iq] = c_pow(eps1, expRatio)
  tab.epsold = eps
  tab.kopt = KMAXX - 1
  for k in 1 ..< KMAXX - 1:
    if tab.a[k + 1] > tab.a[k] * tab.alf[k - 1][k]:
      tab.kopt = k
      break
  tab.kmax = tab.kopt

proc modifiedMidpoint(
  rhs: OdeRhs,
  y: openArray[float64],
  dydx: openArray[float64],
  xs: float64,
  htot: float64,
  nstep: int,
  yout: var openArray[float64],
  ym: var openArray[float64],
  yn: var openArray[float64],
  evals: var int
) =
  ## Gragg's modified midpoint step over interval [xs, xs + htot] with nstep substeps.
  let n = y.len
  let h = htot / float64(nstep)
  for i in 0 ..< n:
    ym[i] = y[i]
    yn[i] = y[i] + h * dydx[i]
  var x = xs + h
  rhs(x, yn, yout)
  inc evals
  let h2 = 2.0 * h
  for nn in 2 .. nstep:
    for i in 0 ..< n:
      let swap = ym[i] + h2 * yout[i]
      ym[i] = yn[i]
      yn[i] = swap
    x += h
    rhs(x, yn, yout)
    inc evals
  for i in 0 ..< n:
    yout[i] = 0.5 * (ym[i] + yn[i] + h * yout[i])

proc rzextr(
  tab: var BsTableau,
  iest: int,
  xest: float64,
  yest: openArray[float64],
  yz: var openArray[float64],
  dy: var openArray[float64],
  fx: var openArray[float64]
) =
  ## Neville-type diagonal rational extrapolation (Stoer-Bulirsch) across Gragg midpoint sequence.
  let n = yest.len
  tab.x[iest] = xest
  if iest == 0:
    for j in 0 ..< n:
      yz[j] = yest[j]
      tab.d[j * KMAXX + 0] = yest[j]
      dy[j] = yest[j]
    return

  for k in 0 ..< iest:
    fx[k + 1] = tab.x[iest - k - 1] / xest

  for j in 0 ..< n:
    let base = j * KMAXX
    var v = tab.d[base]
    var c = yest[j]
    tab.d[base] = c
    var yy = c
    for k in 1 .. iest:
      let b1 = fx[k] * v
      var b = b1 - c
      var ddy: float64
      if b != 0.0:
        b = (c - v) / b
        ddy = c * b
        c = b1 * b
      else:
        ddy = v
      if k != iest:
        v = tab.d[base + k]
      tab.d[base + k] = ddy
      yy += ddy
    dy[j] = dy[j] # keep compiler happy; overwritten below
    # Store last correction for error estimation
    var lastCorr = yest[j]
    if iest >= 1:
      # Re-read the final diagonal correction added at k = iest
      lastCorr = tab.d[base + iest]
    dy[j] = lastCorr
    yz[j] = yy

proc bsStep(
  tab: var BsTableau,
  rhs: OdeRhs,
  y: var seq[float64],
  dydx: openArray[float64],
  xx: var float64,
  htry: float64,
  eps: float64,
  yscal: openArray[float64],
  hdid: var float64,
  hnext: var float64,
  stats: var BsStats
) =
  let n = y.len
  var ysav = newSeq[float64](n)
  var yseq = newSeq[float64](n)
  var yerr = newSeq[float64](n)
  var ym = newSeq[float64](n)
  var yn = newSeq[float64](n)
  var fx = newSeq[float64](IMAXX)
  var err = newSeq[float64](KMAXX)

  var h = htry
  for i in 0 ..< n:
    ysav[i] = y[i]

  if eps != tab.epsold:
    initTableau(tab, n, eps)

  var hnew = h
  var k = 0
  var km = 0
  var reduct = false
  var converged = false

  while true:
    if tab.first or absDet(h - hnew) > 1e-14 * absDet(h):
      tab.first = false
    var exitFlag = false
    for ki in 0 .. tab.kmax:
      k = ki
      let xnew = xx + h
      if xnew == xx:
        break
      modifiedMidpoint(rhs, ysav, dydx, xx, h, tab.nseq[k], yseq, ym, yn, stats.rhsEvals)
      let xest = (h / float64(tab.nseq[k])) * (h / float64(tab.nseq[k]))
      rzextr(tab, k, xest, yseq, y, yerr, fx)
      if k != 0:
        var errmax = TINY
        for i in 0 ..< n:
          errmax = maxDet(errmax, absDet(yerr[i] / yscal[i]))
        errmax /= eps
        km = k - 1
        err[km] = c_pow(errmax / SAFE1, 1.0 / float64(2 * km + 1))

        if (k >= tab.kopt - 1) or tab.first:
          if errmax < 1.0:
            exitFlag = true
            converged = true
            break
          var red = 1.0
          if (k == tab.kmax) or (k == tab.kopt + 1):
            red = SAFE2 / err[km]
            h *= maxDet(minDet(red, REDMIN), REDMAX)
            reduct = true
            exitFlag = true
            break
          elif k == tab.kopt and tab.alf[tab.kopt - 1][tab.kopt] < err[km]:
            red = 1.0 / err[km]
            h *= maxDet(minDet(red, REDMIN), REDMAX)
            reduct = true
            exitFlag = true
            break
          elif tab.kopt == tab.kmax and tab.alf[km][tab.kmax - 1] < err[km]:
            red = tab.alf[km][tab.kmax - 1] * SAFE2 / err[km]
            h *= maxDet(minDet(red, REDMIN), REDMAX)
            reduct = true
            exitFlag = true
            break
          elif tab.alf[km][tab.kopt] < err[km]:
            red = tab.alf[km][tab.kopt - 1] / err[km]
            h *= maxDet(minDet(red, REDMIN), REDMAX)
            reduct = true
            exitFlag = true
            break

    if converged:
      break
    if not exitFlag:
      # Reached kmax without convergence; reduce step and retry
      let red = maxDet(minDet(SAFE2 / err[max(0, km)], REDMIN), REDMAX)
      h *= red
      reduct = true
    inc stats.rejectedSteps

  xx += h
  hdid = h
  if k + 1 > stats.maxOrderUsed:
    stats.maxOrderUsed = k + 1
  inc stats.acceptedSteps

  # Compute optimal order and next step size
  var wrkmin = 1e35
  var scale = 1.0
  for kk in 0 .. km:
    let fact = maxDet(err[kk], SCALMX)
    let work = fact * tab.a[kk + 1]
    if work < wrkmin:
      scale = fact
      wrkmin = work
      tab.kopt = kk + 1
  hnext = h / scale
  if tab.kopt >= k and tab.kopt != tab.kmax and not reduct:
    let fact = maxDet(scale / tab.alf[tab.kopt - 1][tab.kopt], SCALMX)
    if tab.a[tab.kopt + 1] * fact <= wrkmin:
      hnext = h / fact
      inc tab.kopt
  hnew = hnext

proc integrateBs*(
  rhs: OdeRhs,
  y0: openArray[float64],
  t0, t1: float64,
  hInit: float64,
  rtol: float64,
  atol: float64,
  maxSteps: int,
  sampleInterval: float64,
  digest: var uint64
): tuple[yEnd: seq[float64], stats: BsStats] =
  let n = y0.len
  var y = newSeq[float64](n)
  for i in 0 ..< n: y[i] = y0[i]
  var dydx = newSeq[float64](n)
  var yscal = newSeq[float64](n)
  var tab: BsTableau
  initTableau(tab, n, rtol)

  var stats: BsStats
  var t = t0
  var h = if t1 >= t0: absDet(hInit) else: -absDet(hInit)
  var nextSample = t0 + sampleInterval

  for step in 0 ..< maxSteps:
    rhs(t, y, dydx)
    inc stats.rhsEvals
    for i in 0 ..< n:
      yscal[i] = absDet(y[i]) + absDet(h * dydx[i]) + atol / rtol
    if (t + h - t1) * (t + h - t0) > 0.0:
      h = t1 - t
    var hdid = 0.0
    var hnext = 0.0
    bsStep(tab, rhs, y, dydx, t, h, rtol, yscal, hdid, hnext, stats)
    stats.lastH = hdid
    if t >= nextSample:
      for i in 0 ..< n:
        digest = fnvMixF64(digest, y[i])
      nextSample += sampleInterval
    if (t - t1) * (t1 - t0) >= 0.0:
      break
    h = hnext

  (y, stats)
